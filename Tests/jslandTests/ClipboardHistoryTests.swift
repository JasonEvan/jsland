import AppKit
import Testing
@testable import jsland

@MainActor
@Test func clipboardOptInRestoreAndClear() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let history = ClipboardHistory(pasteboard: pasteboard)

    try put("Existing text", on: pasteboard)
    #expect(!history.captureChange())
    history.enable()
    #expect(!history.captureChange())
    #expect(history.items.isEmpty)

    let first = "A\nSecond line  "
    try put(first, on: pasteboard)
    #expect(history.captureChange())
    try put("B", on: pasteboard)
    #expect(history.captureChange())
    #expect(history.items == ["B", first])

    try put("Copied between polls", on: pasteboard)
    #expect(history.restore(at: 1))
    #expect(pasteboard.string(forType: .string) == first)
    #expect(history.items == [first, "Copied between polls", "B"])
    #expect(!history.captureChange())

    try put("B", on: pasteboard)
    #expect(history.captureChange())
    #expect(history.items == ["B", first, "Copied between polls"])
    history.clear()
    #expect(history.items.isEmpty)
    #expect(!history.captureChange())
    #expect(pasteboard.string(forType: .string) == "B")
}

@MainActor
@Test func clipboardIgnoresConcealedTransientAndNonTextItems() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let history = ClipboardHistory(pasteboard: pasteboard)
    history.enable()

    for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] {
        let item = NSPasteboardItem()
        try #require(item.setString("Private text", forType: .string))
        try #require(item.setData(Data(), forType: .init(marker)))
        pasteboard.clearContents()
        try #require(pasteboard.writeObjects([item]))
        #expect(!history.captureChange())
    }
    pasteboard.clearContents()
    try #require(pasteboard.setData(Data([1, 2, 3]), forType: .init("test.binary")))
    #expect(!history.captureChange())
    #expect(history.items.isEmpty)
}

@MainActor
@Test func clipboardRetainsTheTwentyMostRecentDistinctTexts() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let history = ClipboardHistory(pasteboard: pasteboard)
    history.enable()

    for value in 1...21 {
        try put("Item \(value)", on: pasteboard)
        #expect(history.captureChange())
    }
    #expect(history.items == (2...21).reversed().map { "Item \($0)" })
    try put("Item 10", on: pasteboard)
    #expect(history.captureChange())
    #expect(history.items.first == "Item 10")
    #expect(history.items.count == 20)
    #expect(history.items.filter { $0 == "Item 10" }.count == 1)
}

@MainActor
private func put(_ text: String, on pasteboard: NSPasteboard) throws {
    pasteboard.clearContents()
    try #require(pasteboard.setString(text, forType: .string))
}
