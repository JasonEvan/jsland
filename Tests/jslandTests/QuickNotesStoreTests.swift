import Foundation
import Testing
@testable import jsland

@MainActor
@Test func quickNotesFlushReloadAndDelete() throws {
    let directory = try makeNotesFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("nested/notes.json")
    let store = QuickNotesStore(fileURL: file)
    try store.load()
    let textID = store.create(.text)
    let checklistID = store.create(.checklist)
    store.update(textID) {
        $0.title = "  Exact title \n"
        $0.body = "\n  First line\nSecond line  "
    }
    store.update(checklistID) {
        var checked = QuickNote.Item(text: " first ")
        checked.isChecked = true
        $0.items = [checked, QuickNote.Item(text: "second\nline")]
        $0.isPinned = true
    }
    #expect(store.saveState == .pending)
    #expect(store.flush())
    #expect(store.flush())
    #expect(store.saveState == .saved)

    let reloaded = QuickNotesStore(fileURL: file)
    try reloaded.load()
    let text = try #require(reloaded.note(textID))
    let checklist = try #require(reloaded.note(checklistID))
    #expect(text.title == "  Exact title \n")
    #expect(text.body == "\n  First line\nSecond line  ")
    #expect(text.displayTitle == "Exact title")
    #expect(checklist.displayTitle == "Untitled checklist")
    #expect(checklist.items.map(\.text) == [" first ", "second\nline"])
    #expect(checklist.items.map(\.isChecked) == [true, false])
    #expect(reloaded.sortedNotes.map(\.id) == [checklistID, textID])
    reloaded.delete(checklistID)
    #expect(reloaded.flush())
    let afterDelete = QuickNotesStore(fileURL: file)
    try afterDelete.load()
    #expect(afterDelete.sortedNotes.map(\.id) == [textID])
}

@MainActor
@Test func quickNotesDebouncedAutosavePersistsLatestEdit() async throws {
    let directory = try makeNotesFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("notes.json")
    let store = QuickNotesStore(fileURL: file)
    try store.load()
    var states: [QuickNotesStore.SaveState] = []
    store.onSaveStateChange = { states.append($0) }
    let id = store.create(.text)
    store.update(id) { $0.body = "first" }
    try await Task.sleep(nanoseconds: 200_000_000)
    store.update(id) { $0.body = "\n  latest  \n" }
    try await Task.sleep(nanoseconds: 600_000_000)
    #expect(store.saveState == .saved)
    #expect(states == [.pending, .saved])
    let reloaded = QuickNotesStore(fileURL: file)
    try reloaded.load()
    #expect(reloaded.note(id)?.body == "\n  latest  \n")
    #expect(reloaded.note(id)?.displayTitle == "latest")
}

@MainActor
@Test func quickNotesPinnedRecentAndStableTieOrder() throws {
    let directory = try makeNotesFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("notes.json")
    let old = Date(timeIntervalSince1970: 1)
    let new = Date(timeIntervalSince1970: 2)
    func makeNote(_ pinned: Bool, _ date: Date) -> QuickNote {
        QuickNote(id: UUID(), kind: .text, title: "", body: "", items: [], isPinned: pinned, updatedAt: date)
    }
    let first = makeNote(false, new)
    let pinnedOld = makeNote(true, old)
    let second = makeNote(false, new)
    let pinnedNew = makeNote(true, new)
    try JSONEncoder().encode([first, pinnedOld, second, pinnedNew]).write(to: file)
    let store = QuickNotesStore(fileURL: file)
    try store.load()
    #expect(store.sortedNotes.map(\.id) == [pinnedNew.id, pinnedOld.id, first.id, second.id])
    store.update(first.id) { $0.body = "updated" }
    try store.load()
    #expect(store.note(first.id)?.body == "updated")
    #expect(store.sortedNotes.map(\.id) == [pinnedNew.id, pinnedOld.id, first.id, second.id])
    #expect(store.flush())
}

@MainActor
@Test func quickNotesDoesNotOverwriteCorruptFile() throws {
    let directory = try makeNotesFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("notes.json")
    let corrupt = Data("not json".utf8)
    try corrupt.write(to: file)
    let store = QuickNotesStore(fileURL: file)
    #expect(throws: (any Error).self) { try store.load() }
    #expect(!store.flush())
    #expect(try Data(contentsOf: file) == corrupt)
    try Data("[]".utf8).write(to: file)
    try store.load()
    #expect(store.sortedNotes.isEmpty)
}

@MainActor
@Test func quickNotesFailedSaveRetainsDirtyDataForRetry() throws {
    let directory = try makeNotesFixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let parent = directory.appendingPathComponent("blocked")
    let file = parent.appendingPathComponent("notes.json")
    let store = QuickNotesStore(fileURL: file)
    try store.load()
    let id = store.create(.text)
    store.update(id) { $0.body = "retain me" }
    try Data("block directory creation".utf8).write(to: parent)
    #expect(!store.flush())
    #expect(store.saveState == .failed)
    #expect(store.note(id)?.body == "retain me")
    try FileManager.default.removeItem(at: parent)
    #expect(store.flush())
    #expect(store.saveState == .saved)
    let reloaded = QuickNotesStore(fileURL: file)
    try reloaded.load()
    #expect(reloaded.note(id)?.body == "retain me")
}

private func makeNotesFixtureDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}
