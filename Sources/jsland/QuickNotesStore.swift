import Foundation

struct QuickNote: Codable, Identifiable {
    enum Kind: String, Codable {
        case text, checklist
    }

    struct Item: Codable, Identifiable {
        let id: UUID
        var text: String
        var isChecked: Bool

        init(text: String = "") {
            id = UUID()
            self.text = text
            isChecked = false
        }
    }

    let id: UUID
    let kind: Kind
    var title: String
    var body: String
    var items: [Item]
    var isPinned: Bool
    var updatedAt: Date

    var displayTitle: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty { return trimmedTitle }
        for line in body.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return kind == .text ? "Untitled note" : "Untitled checklist"
    }
}

@MainActor
final class QuickNotesStore {
    enum SaveState {
        case saved, pending, failed
    }

    private let suppliedFileURL: URL?
    private var fileURL: URL?
    private var notes: [QuickNote] = []
    private var loaded = false
    private var dirty = false
    private var saveTask: Task<Void, Never>?

    private(set) var saveState: SaveState = .saved {
        didSet {
            if saveState != oldValue { onSaveStateChange?(saveState) }
        }
    }
    var onSaveStateChange: ((SaveState) -> Void)?

    init(fileURL: URL? = nil) {
        suppliedFileURL = fileURL
    }

    func load() throws {
        guard !loaded else { return }
        let url: URL
        if let suppliedFileURL {
            url = suppliedFileURL
        } else {
            url = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
                .appendingPathComponent("jsland", isDirectory: true)
                .appendingPathComponent("notes.json")
        }
        do {
            let data = try Data(contentsOf: url)
            notes = try JSONDecoder().decode([QuickNote].self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            notes = []
        }
        fileURL = url
        loaded = true
    }

    var sortedNotes: [QuickNote] {
        notes.enumerated().sorted { left, right in
            if left.element.isPinned != right.element.isPinned {
                return left.element.isPinned
            }
            if left.element.updatedAt != right.element.updatedAt {
                return left.element.updatedAt > right.element.updatedAt
            }
            return left.offset < right.offset
        }.map(\.element)
    }

    func note(_ id: UUID) -> QuickNote? {
        notes.first { $0.id == id }
    }

    func create(_ kind: QuickNote.Kind) -> UUID {
        precondition(loaded, "Load notes before editing them")
        let note = QuickNote(id: UUID(), kind: kind, title: "", body: "", items: [], isPinned: false, updatedAt: Date())
        notes.append(note)
        scheduleSave()
        return note.id
    }

    func update(_ id: UUID, _ edit: (inout QuickNote) -> Void) {
        precondition(loaded, "Load notes before editing them")
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        edit(&notes[index])
        notes[index].updatedAt = Date()
        scheduleSave()
    }

    func delete(_ id: UUID) {
        precondition(loaded, "Load notes before editing them")
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes.remove(at: index)
        scheduleSave()
    }

    @discardableResult
    func flush() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        guard loaded, let fileURL else { return false }
        guard dirty else { return true }
        do {
            let data = try JSONEncoder().encode(notes)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            dirty = false
            saveState = .saved
            return true
        } catch {
            saveState = .failed
            return false
        }
    }

    private func scheduleSave() {
        dirty = true
        saveState = .pending
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch {
                return
            }
            self?.flush()
        }
    }
}
