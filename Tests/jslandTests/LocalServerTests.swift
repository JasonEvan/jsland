import Foundation
import Testing
@testable import jsland

@Test func localServerParserFindsLocalHTTPCandidatesAndDeduplicatesPorts() {
    let output = """
    p651
    crapportd
    f11
    n*:49560
    f12
    n*:49560
    p874
    cAirPlay Receiver
    f6
    n*:7000
    f8
    n*:5000
    p1276
    cOrca
    f90
    n127.0.0.1:49307
    p4242
    cnode
    f12
    n127.0.0.1:3000
    f13
    n[::1]:3000
    p4243
    cpython3
    f7
    n*:8080
    p9999
    cjsland
    f9
    n127.0.0.1:9999
    p7777
    cworker
    f5
    n192.168.1.25:9000
    """
    let candidates = LocalServerParser.parseListeners(output, excludingPID: 9999)
    #expect(candidates.map(\.port) == [3000, 8080, 49307])
    #expect(candidates.map(\.processName) == ["node", "python3", "Orca"])
    #expect(candidates[0].pid == 4242)
    #expect(candidates[0].address == "127.0.0.1:3000")
}

@Test func localServerParserRecognizesLoopbackAndRejectsRemoteAddresses() {
    #expect(LocalServerParser.isLocalHost("localhost"))
    #expect(LocalServerParser.isLocalHost("127.0.0.1"))
    #expect(LocalServerParser.isLocalHost("127.42.0.1"))
    #expect(LocalServerParser.isLocalHost("[::1]"))
    #expect(LocalServerParser.isLocalHost("*"))
    #expect(LocalServerParser.isLocalHost("0.0.0.0"))
    #expect(LocalServerParser.isLocalHost("[::]"))
    #expect(!LocalServerParser.isLocalHost("192.168.1.25"))
    #expect(!LocalServerParser.isLocalHost("example.com"))
    #expect(LocalServerParser.parseAddress("127.0.0.1:5173", pid: 1, command: "vite")?.port == 5173)
    #expect(LocalServerParser.parseAddress("[::1]:3000", pid: 1, command: "node")?.port == 3000)
    #expect(LocalServerParser.parseAddress("192.168.1.25:3000", pid: 1, command: "node") == nil)
    #expect(LocalServerParser.parseAddress("127.0.0.1:0", pid: 1, command: "node") == nil)
    #expect(LocalServerParser.parseAddress("127.0.0.1:70000", pid: 1, command: "node") == nil)
}

@Test func localServerParserFiltersBundledAppServices() {
    let paths = LocalServerParser.parseProcessPaths("""
        1276 /Applications/Orca.app/Contents/MacOS/Orca
        4242 /usr/local/bin/node
        4243 /Library/Frameworks/Python.framework/Versions/3.11/Resources/Python.app/Contents/MacOS/Python
        4244 /Applications/Docker.app/Contents/MacOS/com.docker.backend
        4245 /System/Library/CoreServices/Foo
    """)
    #expect(paths[1276] == "/Applications/Orca.app/Contents/MacOS/Orca")
    #expect(paths[4243]?.hasSuffix("Python") == true)
    let candidates = [
        LocalServerCandidate(pid: 1276, processName: "Orca", port: 6768, address: "*:6768"),
        LocalServerCandidate(pid: 4242, processName: "node", port: 3000, address: "127.0.0.1:3000"),
        LocalServerCandidate(pid: 4243, processName: "Python", port: 8000, address: "127.0.0.1:8000"),
        LocalServerCandidate(pid: 4244, processName: "com.docker.backend", port: 8080, address: "*:8080"),
        LocalServerCandidate(pid: 4245, processName: "Foo", port: 9000, address: "127.0.0.1:9000"),
    ]
    let filtered = LocalServerParser.filterBundledApps(candidates, executablePaths: paths)
    #expect(filtered.map(\.port) == [3000, 8000, 8080])
    #expect(LocalServerParser.shouldIgnoreExecutable("/System/Library/CoreServices/Foo", processName: "Foo"))
    #expect(!LocalServerParser.shouldIgnoreExecutable("/usr/local/bin/node", processName: "node"))
}

@Test func localServerModelBuildsBrowserFacingAddress() throws {
    let server = LocalServer(port: 3000, processName: "node", scheme: "http", url: try #require(URL(string: "http://localhost:3000")))
    #expect(server.id == 3000)
    #expect(server.displayAddress == "localhost:3000")
    #expect(server.displayURL == "http://localhost:3000")
    #expect(LocalServerSnapshot.loading.status == .loading)
    #expect(LocalServerSnapshot.loading.servers.isEmpty)
}
