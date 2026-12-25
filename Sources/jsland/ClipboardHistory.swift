import AppKit

@MainActor
final class ClipboardHistory {
    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int?
    private(set) var items: [String] = []

    var isEnabled: Bool { lastChangeCount != nil }

    init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    func enable() {
        guard !isEnabled else { return }
        lastChangeCount = pasteboard.changeCount
    }

    @discardableResult
    func captureChange() -> Bool {
        guard let lastChangeCount else { return false }
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return false }
        self.lastChangeCount = changeCount

        guard let types = pasteboard.types, types.contains(.string),
              !types.contains(.init("org.nspasteboard.ConcealedType")),
              !types.contains(.init("org.nspasteboard.TransientType")),
              let text = pasteboard.string(forType: .string), !text.isEmpty,
              pasteboard.changeCount == changeCount else { return false }
        return record(text)
    }

    func restore(at index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        let text = items[index]
        // Keep a pending copy if the user clicks a row before the next poll.
        captureChange()
        pasteboard.clearContents()
        let copied = pasteboard.setString(text, forType: .string)
        lastChangeCount = pasteboard.changeCount
        if copied { record(text) }
        return copied
    }

    func clear() {
        guard isEnabled else { return }
        items.removeAll()
        lastChangeCount = pasteboard.changeCount
    }

    @discardableResult
    private func record(_ text: String) -> Bool {
        // Swift String equality folds canonically equivalent Unicode; keep the exact copied text.
        if let index = items.firstIndex(where: { $0.utf8.elementsEqual(text.utf8) }) {
            guard index != 0 else { return false }
            items.remove(at: index)
        } else if items.count == 20 {
            items.removeLast()
        }
        items.insert(text, at: 0)
        return true
    }
}
