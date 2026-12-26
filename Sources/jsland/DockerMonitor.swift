import Foundation

enum DockerConnectionStatus: Equatable {
    case loading
    case ready
    case cliMissing
    case daemonUnavailable
    case failed(String)
}

enum DockerContainerState: Equatable {
    case running
    case paused
    case exited
    case restarting
    case created
    case dead
    case unknown(String)

    var label: String {
        switch self {
        case .running: return "Running"
        case .paused: return "Paused"
        case .exited: return "Exited"
        case .restarting: return "Restarting"
        case .created: return "Created"
        case .dead: return "Dead"
        case .unknown(let raw):
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "Unknown" }
            return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
        }
    }
}

struct DockerPort: Equatable, Hashable {
    let display: String
    let hostPort: String?
    let containerPort: String?
    let proto: String?
    let hostIP: String?
}

struct DockerContainer: Equatable, Identifiable {
    let id: String
    let name: String
    let image: String
    let state: DockerContainerState
    let status: String
    let ports: [DockerPort]
    var cpuPercent: Double?
    var memoryUsage: String?
    var memoryLimit: String?
    var memoryPercent: Double?

    var isRunning: Bool { state == .running }
}

struct DockerSnapshot: Equatable {
    let status: DockerConnectionStatus
    let containers: [DockerContainer]

    static var loading: DockerSnapshot {
        DockerSnapshot(status: .loading, containers: [])
    }

    var runningCount: Int { containers.filter(\.isRunning).count }
    var totalCount: Int { containers.count }
}

@MainActor
protocol DockerMonitoring: AnyObject {
    func load() async -> DockerSnapshot
}

struct DockerCommandResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

@MainActor
final class DockerCLI: DockerMonitoring {
    private let executablePath: String?

    init(executablePath: String? = nil) {
        self.executablePath = executablePath
    }

    func load() async -> DockerSnapshot {
        guard let executable = resolvedExecutable() else {
            return DockerSnapshot(status: .cliMissing, containers: [])
        }

        let listing = await Self.run(
            executable: executable,
            arguments: ["ps", "--all", "--no-trunc", "--format", "{{json .}}"]
        )
        guard listing.exitCode == 0 else {
            return Self.failureSnapshot(from: listing)
        }

        let containers = DockerParser.parseContainers(listing.stdout)
        guard containers.contains(where: \.isRunning) else {
            return DockerSnapshot(status: .ready, containers: containers)
        }

        let stats = await Self.run(
            executable: executable,
            arguments: ["stats", "--no-stream", "--no-trunc", "--format", "{{json .}}"]
        )
        let merged = stats.exitCode == 0
            ? DockerParser.applyStats(stats.stdout, to: containers)
            : containers
        return DockerSnapshot(status: .ready, containers: merged)
    }

    private func resolvedExecutable() -> String? {
        if let executablePath {
            return FileManager.default.isExecutableFile(atPath: executablePath) ? executablePath : nil
        }
        return Self.defaultExecutablePath()
    }

    nonisolated static func defaultExecutablePath() -> String? {
        let pathEntries = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { "\($0)/docker" }
        let common = [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "/opt/local/bin/docker",
            "/usr/bin/docker",
            "/bin/docker",
        ]
        let candidates = pathEntries + common
        var seen = Set<String>()
        return candidates.first { candidate in
            seen.insert(candidate).inserted && FileManager.default.isExecutableFile(atPath: candidate)
        }
    }

    private nonisolated static func run(executable: String, arguments: [String]) async -> DockerCommandResult {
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
                return DockerCommandResult(exitCode: 127, stdout: "", stderr: error.localizedDescription)
            }
            process.waitUntilExit()
            let outData = stdout.fileHandleForReading.readDataToEndOfFile()
            let errData = stderr.fileHandleForReading.readDataToEndOfFile()
            return DockerCommandResult(
                exitCode: process.terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            )
        }.value
    }

    private nonisolated static func failureSnapshot(from result: DockerCommandResult) -> DockerSnapshot {
        let output = (result.stderr + "\n" + result.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = output.lowercased()
        let daemonMarkers = [
            "cannot connect to the docker daemon",
            "error during connect",
            "failed to connect to the docker api",
            "is the docker daemon running",
            "connection refused",
            "pipe/docker",
            "docker engine",
            "dial unix",
        ]
        if daemonMarkers.contains(where: lower.contains) {
            return DockerSnapshot(status: .daemonUnavailable, containers: [])
        }
        if lower.contains("command not found") || lower.contains("no such file or directory") {
            return DockerSnapshot(status: .cliMissing, containers: [])
        }
        let firstLine = output.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Docker command failed"
        let message = String(firstLine.prefix(160))
        return DockerSnapshot(status: .failed(message), containers: [])
    }
}

enum DockerParser {
    nonisolated static func parseContainers(_ output: String) -> [DockerContainer] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let object = jsonObject(trimmed) else { return nil }
            let id = string(object, "ID") ?? string(object, "Id") ?? ""
            guard !id.isEmpty else { return nil }
            let rawState = (string(object, "State") ?? "").lowercased()
            let rawStatus = string(object, "Status") ?? ""
            let state = containerState(rawState, status: rawStatus)
            let rawName = string(object, "Names") ?? string(object, "Name") ?? ""
            let firstName = rawName.split(separator: ",").first.map(String.init) ?? rawName
            let name = firstName.hasPrefix("/") ? String(firstName.dropFirst()) : firstName
            let image = string(object, "Image") ?? ""
            let ports = parsePorts(string(object, "Ports") ?? "")
            return DockerContainer(
                id: id,
                name: name.isEmpty ? String(id.prefix(12)) : name,
                image: image,
                state: state,
                status: rawStatus.isEmpty ? state.label : rawStatus,
                ports: ports,
                cpuPercent: nil,
                memoryUsage: nil,
                memoryLimit: nil,
                memoryPercent: nil
            )
        }
    }

    nonisolated static func parsePorts(_ raw: String) -> [DockerPort] {
        raw.split(separator: ",").compactMap { part in
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return nil }
            var hostIP: String?
            var hostPort: String?
            var containerPort: String?
            var proto: String?

            let containerPart: String
            if let arrow = token.range(of: "->") {
                let hostPart = String(token[..<arrow.lowerBound])
                containerPart = String(token[arrow.upperBound...])
                if let colon = hostPart.lastIndex(of: ":") {
                    hostPort = String(hostPart[hostPart.index(after: colon)...])
                    let ip = String(hostPart[..<colon])
                    hostIP = ip.isEmpty ? nil : ip
                } else {
                    hostPort = hostPart
                }
            } else {
                containerPart = token
            }

            if let slash = containerPart.lastIndex(of: "/") {
                containerPort = String(containerPart[..<slash])
                proto = String(containerPart[containerPart.index(after: slash)...])
            } else {
                containerPort = containerPart
            }
            return DockerPort(
                display: token,
                hostPort: hostPort?.isEmpty == true ? nil : hostPort,
                containerPort: containerPort?.isEmpty == true ? nil : containerPort,
                proto: proto?.isEmpty == true ? nil : proto,
                hostIP: hostIP?.isEmpty == true ? nil : hostIP
            )
        }
    }

    nonisolated static func applyStats(_ output: String, to containers: [DockerContainer]) -> [DockerContainer] {
        struct Stats {
            let id: String
            let name: String
            let cpu: Double?
            let memoryPercent: Double?
            let memoryUsage: String?
            let memoryLimit: String?
        }

        let stats: [Stats] = output.split(whereSeparator: \.isNewline).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let object = jsonObject(trimmed) else { return nil }
            let usageParts = (string(object, "MemUsage") ?? "")
                .split(separator: "/", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return Stats(
                id: string(object, "ID") ?? string(object, "Container") ?? "",
                name: string(object, "Name") ?? "",
                cpu: percent(string(object, "CPUPerc")),
                memoryPercent: percent(string(object, "MemPerc")),
                memoryUsage: usageParts.first.flatMap { ($0.isEmpty || $0 == "--") ? nil : $0 },
                memoryLimit: usageParts.count > 1 ? ((usageParts[1].isEmpty || usageParts[1] == "--") ? nil : usageParts[1]) : nil
            )
        }

        return containers.map { container in
            guard container.isRunning,
                  let match = stats.first(where: {
                      matches(container, statsID: $0.id, statsName: $0.name)
                  }) else {
                return container
            }
            var updated = container
            updated.cpuPercent = match.cpu
            updated.memoryPercent = match.memoryPercent
            updated.memoryUsage = match.memoryUsage
            updated.memoryLimit = match.memoryLimit
            return updated
        }
    }

    private nonisolated static func matches(_ container: DockerContainer, statsID: String, statsName: String) -> Bool {
        if !statsID.isEmpty {
            if statsID == container.id { return true }
            if statsID.count >= 6 && container.id.hasPrefix(statsID) { return true }
            if container.id.count >= 6 && statsID.hasPrefix(container.id) { return true }
        }
        return !statsName.isEmpty && statsName == container.name
    }

    private nonisolated static func containerState(_ raw: String, status: String) -> DockerContainerState {
        switch raw {
        case "running": return .running
        case "paused": return .paused
        case "exited": return .exited
        case "restarting": return .restarting
        case "created": return .created
        case "dead": return .dead
        default:
            if raw.isEmpty && status.lowercased().hasPrefix("up") { return .running }
            return .unknown(raw)
        }
    }

    private nonisolated static func jsonObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    private nonisolated static func string(_ object: [String: Any], _ key: String) -> String? {
        object[key] as? String
    }

    private nonisolated static func percent(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "--" else { return nil }
        let value = trimmed.hasSuffix("%") ? String(trimmed.dropLast()) : trimmed
        guard let number = Double(value), number.isFinite else { return nil }
        return number
    }
}
