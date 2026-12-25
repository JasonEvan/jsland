import AppKit
import Testing
@testable import jsland

@MainActor
@Test func shelfReceivesMultipleFilesAndExportsOriginalURLWithoutConsumingIt() throws {
    let directory = try makeShelfFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (first, second) = (directory.appendingPathComponent("first.png"), directory.appendingPathComponent("second.jpg"))
    let bytes = Data([1, 2, 3])
    try bytes.write(to: first)
    try Data([4, 5]).write(to: second)
    let incoming = NSPasteboard.withUniqueName()
    let outgoing = NSPasteboard.withUniqueName()
    defer { incoming.releaseGlobally(); outgoing.releaseGlobally() }
    var shelf = ShelfFiles()

    try #require(incoming.writeObjects([first as NSURL, second as NSURL]))
    #expect(ShelfFiles.canRead(incoming))
    let accepted = shelf.receive(from: incoming)
    let acceptedDuplicate = shelf.receive(from: incoming)
    #expect(accepted && acceptedDuplicate)
    #expect(shelf.urls == [first, second])

    let writer = try #require(shelf.writer(at: 0))
    try #require(outgoing.writeObjects([writer]))
    #expect(outgoing.types?.contains(.fileURL) == true)
    let transferred = outgoing.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    #expect(transferred == [first])
    #expect(shelf.urls == [first, second])
    #expect(try Data(contentsOf: first) == bytes)

    shelf.remove(at: 0)
    #expect(shelf.urls == [second])
    #expect(try Data(contentsOf: first) == bytes)
}

@MainActor
@Test func shelfRejectsNonFilesAndStopsDraggingMissingReferences() throws {
    let directory = try makeShelfFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("available.png")
    let missing = directory.appendingPathComponent("missing.png")
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    var shelf = ShelfFiles()

    try #require(pasteboard.setString("Plain text", forType: .string))
    #expect(!ShelfFiles.canRead(pasteboard))
    let acceptedText = shelf.receive(from: pasteboard)
    #expect(!acceptedText)
    pasteboard.clearContents()
    let remote = try #require(URL(string: "https://example.com/example.png"))
    try #require(pasteboard.writeObjects([directory as NSURL, missing as NSURL, remote as NSURL]))
    let acceptedInvalidFiles = shelf.receive(from: pasteboard)
    #expect(!acceptedInvalidFiles)
    #expect(shelf.urls.isEmpty)

    try Data([1]).write(to: file)
    pasteboard.clearContents()
    try #require(pasteboard.writeObjects([file as NSURL]))
    let acceptedFile = shelf.receive(from: pasteboard)
    #expect(acceptedFile)
    try FileManager.default.removeItem(at: file)
    #expect(shelf.writer(at: 0) == nil)
    #expect(shelf.urls == [file])
    shelf.remove(at: 0)
    #expect(shelf.urls.isEmpty)
}

private func makeShelfFixtureDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}
