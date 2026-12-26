import Foundation
import Darwin

enum LocalServerStatus: Equatable {
    case loading
    case ready
    case failed(String)
}

struct LocalServer: Equatable, Identifiable, Sendable {
    let port: Int
    let processName: String
    let scheme: String
    let url: URL

    var id: Int { port }
    var displayAddress: String { "localhost:\(port)" }
    var displayURL: String { "\(scheme)://localhost:\(port)" }
}

struct LocalServerSnapshot: Equatable, Sendable {
    let status: LocalServerStatus
    let servers: [LocalServer]

    static var loading: LocalServerSnapshot {
        LocalServerSnapshot(status: .loading, servers: [])
    }
}

struct LocalServerCandidate: Equatable, Sendable {
    let pid: Int
    let processName: String
    let port: Int
    let address: String
}

@MainActor
protocol LocalServerMonitoring: AnyObject {
    func load() async -> LocalServerSnapshot
}

@MainActor
final class LocalServerDetector: LocalServerMonitoring {
    private let lsofPath: String?

    init(lsofPath: String? = nil) {
        self.lsofPath = lsofPath
    }

    func load() async -> LocalServerSnapshot {
        guard let executable = resolvedLsof() else {
            return LocalServerSnapshot(status: .failed("lsof is not available"), servers: [])
        }
        let uid = String(getuid())
        let result = await Self.runCommand(
            executable: executable,
            arguments: ["-a", "-u", uid, "-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]
        )
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.exitCode != 0 && stdout.isEmpty {
            // lsof exits with 1 when no matching files are open.
            if result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return LocalServerSnapshot(status: .ready, servers: [])
            }
            let firstLine = result.stderr.split(whereSeparator: \.isNewline).first.map(String.init) ?? "lsof failed"
            return LocalServerSnapshot(status: .failed(String(firstLine.prefix(160))), servers: [])
        }

        let rawCandidates = LocalServerParser.parseListeners(result.stdout, excludingPID: Int(getpid()))
        guard !rawCandidates.isEmpty else {
            return LocalServerSnapshot(status: .ready, servers: [])
        }
        let paths = await Self.processPaths()
        let candidates = LocalServerParser.filterBundledApps(rawCandidates, executablePaths: paths)
        guard !candidates.isEmpty else {
            return LocalServerSnapshot(status: .ready, servers: [])
        }

        let servers = await withTaskGroup(of: LocalServer?.self) { group in
            for candidate in candidates {
                group.addTask { await Self.probe(candidate) }
            }
            var found: [LocalServer] = []
            for await server in group {
                if let server { found.append(server) }
            }
            return found.sorted { $0.port < $1.port }
        }
        return LocalServerSnapshot(status: .ready, servers: servers)
    }

    private func resolvedLsof() -> String? {
        if let lsofPath {
            return FileManager.default.isExecutableFile(atPath: lsofPath) ? lsofPath : nil
        }
        let candidates = ["/usr/sbin/lsof", "/usr/bin/lsof", "/sbin/lsof"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private nonisolated static func probe(_ candidate: LocalServerCandidate) async -> LocalServer? {
        guard let url = URL(string: "http://localhost:\(candidate.port)") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 0.7)
        request.httpMethod = "HEAD"
        request.setValue("jsland-local-server-probe", forHTTPHeaderField: "User-Agent")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard response is HTTPURLResponse else { return nil }
            return LocalServer(port: candidate.port, processName: candidate.processName, scheme: "http", url: url)
        } catch {
            return nil
        }
    }

    private nonisolated static func processPaths() async -> [Int: String] {
        let ps = "/bin/ps"
        guard FileManager.default.isExecutableFile(atPath: ps) else { return [:] }
        let result = await runCommand(executable: ps, arguments: ["-ax", "-o", "pid=,comm="])
        guard result.exitCode == 0 else { return [:] }
        return LocalServerParser.parseProcessPaths(result.stdout)
    }

    private nonisolated static func runCommand(executable: String, arguments: [String]) async -> LocalServerCommandResult {
        await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            do {
                try process.run()
            } catch {
                return LocalServerCommandResult(exitCode: 127, stdout: "", stderr: error.localizedDescription)
            }
            process.waitUntilExit()
            let outData = stdout.fileHandleForReading.readDataToEndOfFile()
            let errData = stderr.fileHandleForReading.readDataToEndOfFile()
            return LocalServerCommandResult(
                exitCode: process.terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            )
        }.value
    }
}

private struct LocalServerCommandResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

enum LocalServerParser {
    nonisolated static func parseListeners(_ output: String, excludingPID: Int? = nil) -> [LocalServerCandidate] {
        var currentPID: Int?
        var currentCommand = ""
        var seenPorts = Set<Int>()
        var result: [LocalServerCandidate] = []

        for line in output.split(whereSeparator: \.isNewline) {
            guard let field = line.first else { continue }
            let value = String(line.dropFirst())
            switch field {
            case "p":
                currentPID = Int(value)
                currentCommand = ""
            case "c":
                currentCommand = value
            case "n":
                guard let pid = currentPID, pid != excludingPID,
                      !isSystemProcess(currentCommand),
                      let candidate = parseAddress(value, pid: pid, command: currentCommand),
                      seenPorts.insert(candidate.port).inserted else { continue }
                result.append(candidate)
            default:
                continue
            }
        }
        return result.sorted { $0.port < $1.port }
    }

    nonisolated static func parseAddress(_ raw: String, pid: Int, command: String) -> LocalServerCandidate? {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " (LISTEN)", with: "")
        guard !address.contains("->"), let colon = address.lastIndex(of: ":") else { return nil }
        let host = String(address[..<colon]).lowercased()
        let portText = String(address[address.index(after: colon)...])
        guard let port = Int(portText), (1...65_535).contains(port), isLocalHost(host) else { return nil }
        return LocalServerCandidate(pid: pid, processName: command, port: port, address: address)
    }

    nonisolated static func parseProcessPaths(_ output: String) -> [Int: String] {
        var paths: [Int: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let split = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let pidText = String(trimmed[..<split])
            let path = trimmed[split...].trimmingCharacters(in: .whitespacesAndNewlines)
            if let pid = Int(pidText), !path.isEmpty { paths[pid] = path }
        }
        return paths
    }

    nonisolated static func filterBundledApps(_ candidates: [LocalServerCandidate], executablePaths: [Int: String]) -> [LocalServerCandidate] {
        candidates.filter { candidate in
            guard let path = executablePaths[candidate.pid] else { return true }
            return !shouldIgnoreExecutable(path, processName: candidate.processName)
        }
    }

    nonisolated static func shouldIgnoreExecutable(_ path: String, processName: String) -> Bool {
        let lowerPath = path.lowercased()
        if lowerPath.hasPrefix("/system/") || lowerPath.hasPrefix("/usr/libexec/") { return true }
        guard lowerPath.contains(".app/contents/") else { return false }
        let lowerName = processName.lowercased()
        let allowedApps = ["python", "docker", "orbstack", "podman", "colima", "rancher", "lima"]
        return !allowedApps.contains { lowerName.contains($0) || lowerPath.contains("/\($0)") }
    }

    nonisolated static func isLocalHost(_ host: String) -> Bool {
        host == "*" || host == "0.0.0.0" || host == "::" || host == "[::]" ||
            host == "localhost" || host == "::1" || host == "[::1]" || host.hasPrefix("127.")
    }

    private nonisolated static func isSystemProcess(_ command: String) -> Bool {
        let lower = command.lowercased()
        let blocked = [
            "rapportd", "airplay", "controlcenter", "sharingd", "mdnsresponder",
            "launchd", "systemuiserver", "spotlight", "windowserver", "dock",
            "finder", "coreaudiod", "bluetoothd", "nsurlsessiond", "nsurlstoraged",
            "networkd", "remoted", "screensharingd", "universalcontrol", "jsland",
        ]
        return blocked.contains { lower == $0 || lower.hasPrefix($0) }
    }
}
