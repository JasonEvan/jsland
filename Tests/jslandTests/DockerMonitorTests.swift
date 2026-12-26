import Foundation
import Testing
@testable import jsland

@Test func dockerParserParsesContainersAndPorts() {
    let output = """
    {"ID":"111111111111","Names":"/web","Image":"nginx:latest","State":"running","Status":"Up 2 minutes","Ports":"0.0.0.0:8080->80/tcp, :::8080->80/tcp"}
    {"ID":"222222222222","Names":"db","Image":"postgres:16","State":"exited","Status":"Exited (0) 1 hour ago","Ports":"5432/tcp"}
    {"not":"valid json"}
    {"ID":"333333333333","Names":"worker","Image":"worker:dev","State":"paused","Status":"Up 5 minutes (Paused)","Ports":""}
    """
    let containers = DockerParser.parseContainers(output)
    #expect(containers.count == 3)
    #expect(containers.map(\.name) == ["web", "db", "worker"])
    #expect(containers.map(\.state) == [.running, .exited, .paused])
    #expect(containers[0].state.label == "Running")
    #expect(containers[0].image == "nginx:latest")
    #expect(containers[0].ports.count == 2)
    #expect(containers[0].ports[0] == DockerPort(display: "0.0.0.0:8080->80/tcp", hostPort: "8080", containerPort: "80", proto: "tcp", hostIP: "0.0.0.0"))
    #expect(containers[0].ports[1].hostIP == "::")
    #expect(containers[0].ports[1].hostPort == "8080")
    #expect(containers[1].ports == [DockerPort(display: "5432/tcp", hostPort: nil, containerPort: "5432", proto: "tcp", hostIP: nil)])
    #expect(containers[1].ports[0].containerPort == "5432")
    #expect(containers[1].state.label == "Exited")
    #expect(containers[2].state.label == "Paused")
}

@Test func dockerParserAppliesStatsAndHandlesMissingValues() {
    let containers = DockerParser.parseContainers("""
    {"ID":"abcdef1234567890","Names":"api","Image":"api:1","State":"running","Status":"Up","Ports":""}
    {"ID":"fedcba0987654321","Names":"worker","Image":"worker:1","State":"running","Status":"Up","Ports":""}
    {"ID":"1111222233334444","Names":"old","Image":"old:1","State":"exited","Status":"Exited","Ports":""}
    """)
    let stats = """
    {"ID":"abcdef123456","Name":"api","CPUPerc":"0.25%","MemPerc":"1.5%","MemUsage":"12.3MiB / 7.7GiB"}
    {"Container":"fedcba0987654321","Name":"worker","CPUPerc":"--","MemPerc":"--","MemUsage":"-- / --"}
    """
    let merged = DockerParser.applyStats(stats, to: containers)
    #expect(merged[0].cpuPercent == 0.25)
    #expect(merged[0].memoryPercent == 1.5)
    #expect(merged[0].memoryUsage == "12.3MiB")
    #expect(merged[0].memoryLimit == "7.7GiB")
    #expect(merged[1].cpuPercent == nil)
    #expect(merged[1].memoryUsage == nil)
    #expect(merged[2].cpuPercent == nil)
    #expect(merged[2].memoryUsage == nil)
}

@Test func dockerParserReportsEmptyAndUnknownStates() {
    #expect(DockerParser.parseContainers("").isEmpty)
    #expect(DockerParser.parseContainers("\n  \n").isEmpty)
    let unknown = DockerParser.parseContainers("""
    {"ID":"abc","Names":"","Image":"","State":"weird","Status":"","Ports":""}
    """)
    #expect(unknown.count == 1)
    #expect(unknown[0].name == "abc")
    #expect(unknown[0].state == .unknown("weird"))
    #expect(unknown[0].state.label == "Weird")
    let snapshot = DockerSnapshot(status: .ready, containers: unknown)
    #expect(snapshot.runningCount == 0 && snapshot.totalCount == 1)
}

@MainActor
@Test func dockerCLIReportsReadyAndMergesStats() async throws {
    let directory = try makeDockerFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let script = directory.appendingPathComponent("docker")
    try """
    #!/bin/sh
    if [ "$1" = "ps" ]; then
      printf '%s\n' '{"ID":"1234567890abcdef","Names":"web","Image":"nginx:latest","State":"running","Status":"Up 1 minute","Ports":"8080->80/tcp"}'
    elif [ "$1" = "stats" ]; then
      printf '%s\n' '{"ID":"1234567890abcdef","Name":"web","CPUPerc":"0.50%","MemPerc":"2.0%","MemUsage":"4MiB / 2GiB"}'
    fi
    """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

    let snapshot = await DockerCLI(executablePath: script.path).load()
    #expect(snapshot.status == .ready)
    #expect(snapshot.totalCount == 1)
    #expect(snapshot.runningCount == 1)
    #expect(snapshot.containers[0].cpuPercent == 0.5)
    #expect(snapshot.containers[0].memoryUsage == "4MiB")
    #expect(snapshot.containers[0].memoryLimit == "2GiB")
}

@MainActor
@Test func dockerCLIClassifiesMissingCLIAndDaemonUnavailable() async throws {
    let missing = await DockerCLI(executablePath: "/definitely/not/a/docker/binary").load()
    #expect(missing.status == .cliMissing)
    #expect(missing.containers.isEmpty)

    let directory = try makeDockerFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let daemon = directory.appendingPathComponent("daemon")
    try """
    #!/bin/sh
    echo "failed to connect to the docker API at unix:///tmp/docker.sock; check if the path is correct and if the daemon is running: dial unix /tmp/docker.sock: connect: no such file or directory" >&2
    exit 1
    """.write(to: daemon, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: daemon.path)
    let unavailable = await DockerCLI(executablePath: daemon.path).load()
    #expect(unavailable.status == .daemonUnavailable)
    #expect(unavailable.containers.isEmpty)
}

@MainActor
@Test func dockerCLIRetainsContainersWhenStatsFail() async throws {
    let directory = try makeDockerFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let script = directory.appendingPathComponent("docker")
    try """
    #!/bin/sh
    if [ "$1" = "ps" ]; then
      printf '%s\n' '{"ID":"1234567890abcdef","Names":"web","Image":"nginx","State":"running","Status":"Up","Ports":""}'
      exit 0
    fi
    echo "stats unavailable" >&2
    exit 1
    """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let snapshot = await DockerCLI(executablePath: script.path).load()
    #expect(snapshot.status == .ready)
    #expect(snapshot.totalCount == 1)
    #expect(snapshot.containers[0].cpuPercent == nil)
    #expect(snapshot.containers[0].memoryUsage == nil)
}

private func makeDockerFixtureDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("jsland-docker-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func dockerCommandBuilderBuildsSafeActionAndLogArguments() {
    #expect(DockerCommandBuilder.actionArguments(.start, containerID: "abc123") == ["start", "abc123"])
    #expect(DockerCommandBuilder.actionArguments(.stop, containerID: "abc123") == ["stop", "-t", "5", "abc123"])
    #expect(DockerCommandBuilder.actionArguments(.restart, containerID: "abc123") == ["restart", "-t", "5", "abc123"])
    #expect(DockerCommandBuilder.actionArguments(.unpause, containerID: "abc123") == ["unpause", "abc123"])
    #expect(DockerCommandBuilder.logsArguments(containerID: "abc123") == ["logs", "--tail", "200", "abc123"])
    #expect(DockerCommandBuilder.actionArguments(.start, containerID: "--help") == nil)
    #expect(DockerCommandBuilder.actionArguments(.start, containerID: "abc;rm") == nil)
    #expect(DockerCommandBuilder.actionArguments(.start, containerID: "has space") == nil)
    #expect(DockerCommandBuilder.actionArguments(.start, containerID: "") == nil)
    #expect(DockerCommandBuilder.logsArguments(containerID: "-bad") == nil)
}

@Test func dockerParserCleansLogsAndCapsTail() {
    let colored = "\u{001B}[31mred\u{001B}[0m line\r\nnext"
    #expect(DockerParser.cleanLogs(colored) == "red line\nnext")
    let many = (1...205).map { "line \($0)" }.joined(separator: "\n")
    let cleaned = DockerParser.cleanLogs(many)
    let lines = cleaned.components(separatedBy: "\n")
    #expect(lines.count == 200)
    #expect(lines.first == "line 6")
    #expect(lines.last == "line 205")
    #expect(DockerParser.cleanLogs(" \n\n") == "")
}

@MainActor
@Test func dockerCLIPerformsActionsAndReturnsConciseErrors() async throws {
    let directory = try makeDockerFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let script = directory.appendingPathComponent("actions")
    try """
    #!/bin/sh
    printf '%s\\n' "$*" >> "$0.args"
    if [ "$1" = "stop" ] && [ "$4" = "fail" ]; then
      echo "Error response from daemon: No such container: fail" >&2
      exit 1
    fi
    exit 0
    """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let cli = DockerCLI(executablePath: script.path)

    #expect(await cli.perform(.start, containerID: "abc123") == .ok())
    #expect(await cli.perform(.stop, containerID: "abc123") == .ok())
    let failed = await cli.perform(.stop, containerID: "fail")
    #expect(!failed.success)
    #expect(failed.message?.contains("No such container") == true)
    let invalid = await cli.perform(.start, containerID: "--help")
    #expect(!invalid.success && invalid.message == "Invalid container")

    let invocations = try String(contentsOfFile: script.path + ".args", encoding: .utf8)
    #expect(invocations.contains("start abc123"))
    #expect(invocations.contains("stop -t 5 abc123"))
    #expect(invocations.contains("stop -t 5 fail"))
}

@MainActor
@Test func dockerCLILoadsAndCleansLogsWithFailures() async throws {
    let directory = try makeDockerFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let script = directory.appendingPathComponent("logs")
    try """
    #!/bin/sh
    if [ "$4" = "missing" ]; then
      echo "Error response from daemon: No such container: missing" >&2
      exit 1
    fi
    printf '\\033[31mfirst\\033[0m\\nsecond\\n'
    exit 0
    """.write(to: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let cli = DockerCLI(executablePath: script.path)

    let logs = await cli.logs(containerID: "abc123")
    #expect(logs.success)
    #expect(logs.text == "first\nsecond")
    let missing = await cli.logs(containerID: "missing")
    #expect(!missing.success)
    #expect(missing.message?.contains("No such container") == true)
}
