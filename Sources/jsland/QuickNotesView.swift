import AppKit

@MainActor
final class QuickNotesView: NSView, NSTextFieldDelegate, NSTextViewDelegate {
    var onEditingChange: ((Bool) -> Void)?
    private(set) var isEditing = false
    private let store: QuickNotesStore
    private var loaded = false
    private var editingID: UUID?
    private var confirmingID: UUID?
    private let heading = NSTextField(labelWithString: "Quick Notes")
    private let status = NSTextField(labelWithString: "")
    private let actions = NSStackView()
    private let scroll = NSScrollView()
    private let content = NSStackView()
    private var titleField: NotesTextField?
    private var bodyField: NotesTextView?

    init(store: QuickNotesStore = QuickNotesStore()) {
        self.store = store
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        actions.orientation = .horizontal
        actions.spacing = 3
        content.orientation = .vertical
        content.alignment = .width
        content.spacing = 4
        content.edgeInsets = .init(top: 0, left: 0, bottom: 0, right: 0)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = content
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in [heading, actions, scroll, status] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: leadingAnchor),
            heading.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: leadingAnchor, constant: 150),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor),
            actions.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
            actions.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 262),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 34),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -2),
            status.leadingAnchor.constraint(equalTo: leadingAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            status.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            content.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        store.onSaveStateChange = { [weak self] _ in self?.updateStatus() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }

    func showNotes() {
        if !loaded {
            do { try store.load(); loaded = true }
            catch { showLoadError(); return }
        }
        if !isEditing { showList() }
        updateStatus()
    }

    func finishEditing() {
        guard isEditing else { return }
        commitFields()
        _ = store.flush()
        isEditing = false
        editingID = nil
        onEditingChange?(false)
        showList()
    }

    func saveForTermination() -> Bool {
        guard loaded else { return true }
        commitFields()
        return store.flush()
    }

    private func commitFields() {
        window?.makeFirstResponder(nil)
        guard let id = editingID, let note = store.note(id) else { return }
        if let field = titleField, field.stringValue != note.title {
            store.update(id) { $0.title = field.stringValue }
        }
        if let field = bodyField, field.string != note.body {
            store.update(id) { $0.body = field.string }
        }
    }

    private func clear(_ stack: NSStackView) {
        for view in stack.arrangedSubviews { stack.removeArrangedSubview(view); view.removeFromSuperview() }
    }

    private func button(_ title: String, symbol: String? = nil, action: Selector) -> NotesButton {
        let result = NotesButton(title: title, target: self, action: action)
        result.controlSize = .small
        result.bezelStyle = .rounded
        result.toolTip = title
        result.setAccessibilityLabel(title)
        if let symbol {
            result.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            result.imagePosition = .imageOnly
        }
        return result
    }

    private func resetContent() {
        titleField = nil
        bodyField = nil
        clear(actions)
        clear(content)
    }

    private func showLoadError() {
        resetContent()
        heading.stringValue = "Quick Notes"
        let retry = button("Retry loading notes", symbol: "arrow.clockwise", action: #selector(retryLoad))
        actions.addArrangedSubview(retry)
        let message = NSTextField(wrappingLabelWithString: "Couldn’t load notes. Your file was left unchanged.")
        message.font = .systemFont(ofSize: 12)
        message.textColor = .systemRed
        content.addArrangedSubview(message)
        status.stringValue = "Load failed — retry"
        status.textColor = .systemRed
    }

    @objc private func retryLoad() { showNotes() }

    private func showList() {
        guard loaded else { return }
        resetContent()
        heading.stringValue = "Quick Notes"
        actions.addArrangedSubview(button("New text note", symbol: "square.and.pencil", action: #selector(newText)))
        actions.addArrangedSubview(button("New checklist", symbol: "checklist", action: #selector(newChecklist)))
        let notes = store.sortedNotes
        if notes.isEmpty {
            let empty = NSTextField(labelWithString: "No notes yet. Create a note or checklist.")
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = .secondaryLabelColor
            content.addArrangedSubview(empty)
        }
        for note in notes {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fill
            row.spacing = 4
            row.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 4)
            row.wantsLayer = true
            row.layer?.cornerRadius = 7
            row.layer?.borderWidth = 1
            row.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
            row.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
            let open = NotesButton(title: note.displayTitle, target: self, action: #selector(openNote(_:)))
            if note.isPinned {
                open.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)
                open.imagePosition = .imageLeading
            }
            open.noteID = note.id
            open.isBordered = false
            open.alignment = .left
            open.cell?.lineBreakMode = .byTruncatingTail
            open.setAccessibilityLabel("Open \(note.displayTitle)")
            open.setContentHuggingPriority(.defaultLow, for: .horizontal)
            open.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(open)
            let deleting = confirmingID == note.id
            let remove = button(deleting ? "Confirm delete" : "Delete note", symbol: deleting ? nil : "trash", action: #selector(deleteNote(_:)))
            remove.noteID = note.id
            remove.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            row.addArrangedSubview(remove)
            if deleting {
                let cancel = button("Cancel delete", symbol: "xmark", action: #selector(cancelDelete))
                row.addArrangedSubview(cancel)
            }
            content.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                row.widthAnchor.constraint(equalTo: content.widthAnchor),
                row.heightAnchor.constraint(equalToConstant: 29),
            ])
        }
        updateStatus()
    }

    @objc private func newText() { open(store.create(.text)) }
    @objc private func newChecklist() { open(store.create(.checklist)) }
    @objc private func openNote(_ sender: NotesButton) { if let id = sender.noteID { open(id) } }
    @objc private func deleteNote(_ sender: NotesButton) {
        guard let id = sender.noteID else { return }
        if confirmingID == id { store.delete(id); confirmingID = nil }
        else { confirmingID = id }
        showList()
    }
    @objc private func cancelDelete() { confirmingID = nil; showList() }

    private func open(_ id: UUID) {
        guard let note = store.note(id) else { return }
        confirmingID = nil
        editingID = id
        isEditing = true
        renderEditor(note)
        onEditingChange?(true)
        window?.makeFirstResponder(titleField)
    }

    private func renderEditor(_ note: QuickNote) {
        resetContent()
        heading.stringValue = note.kind == .text ? "Edit Note" : "Checklist"
        let pin = button(note.isPinned ? "Unpin note" : "Pin note", symbol: note.isPinned ? "pin.fill" : "pin", action: #selector(togglePin))
        actions.addArrangedSubview(pin)
        if note.kind == .checklist {
            actions.addArrangedSubview(button("Add checklist item", symbol: "plus", action: #selector(addItem)))
        }
        actions.addArrangedSubview(button("Done", action: #selector(done)))
        let title = NotesTextField()
        title.placeholderString = "Title"
        title.stringValue = note.title
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.delegate = self
        title.setAccessibilityLabel("Note title")
        titleField = title
        content.addArrangedSubview(title)
        if note.kind == .text {
            let textScroll = NSScrollView()
            textScroll.drawsBackground = false
            textScroll.hasVerticalScroller = true
            textScroll.autohidesScrollers = true
            let text = NotesTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 50))
            text.string = note.body
            text.font = .systemFont(ofSize: 12)
            text.textColor = .labelColor
            text.drawsBackground = false
            text.isVerticallyResizable = true
            text.isHorizontallyResizable = false
            text.autoresizingMask = .width
            text.textContainer?.widthTracksTextView = true
            text.delegate = self
            text.setAccessibilityLabel("Note body")
            bodyField = text
            textScroll.documentView = text
            content.addArrangedSubview(textScroll)
            textScroll.heightAnchor.constraint(equalToConstant: 55).isActive = true
        } else {
            for item in note.items { addItemRow(item) }
        }
        updateStatus()
    }

    private func addItemRow(_ item: QuickNote.Item) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 4
        let check = NotesButton(checkboxWithTitle: "", target: self, action: #selector(checkItem(_:)))
        check.itemID = item.id
        check.state = item.isChecked ? .on : .off
        check.setAccessibilityLabel("Complete checklist item")
        let field = NotesTextField()
        field.itemID = item.id
        field.stringValue = item.text
        field.placeholderString = "Checklist item"
        field.font = .systemFont(ofSize: 12)
        field.delegate = self
        field.setAccessibilityLabel("Checklist item")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let remove = button("Remove checklist item", symbol: "xmark", action: #selector(removeItem(_:)))
        remove.itemID = item.id
        row.addArrangedSubview(check)
        row.addArrangedSubview(field)
        row.addArrangedSubview(remove)
        content.addArrangedSubview(row)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let id = editingID, let field = notification.object as? NotesTextField else { return }
        if let itemID = field.itemID {
            store.update(id) { note in
                if let index = note.items.firstIndex(where: { $0.id == itemID }) { note.items[index].text = field.stringValue }
            }
        } else { store.update(id) { $0.title = field.stringValue } }
    }

    func textDidChange(_ notification: Notification) {
        guard let id = editingID, let text = notification.object as? NotesTextView else { return }
        store.update(id) { $0.body = text.string }
    }

    @objc private func done() { finishEditing() }
    @objc private func togglePin() {
        guard let id = editingID, let note = store.note(id) else { return }
        store.update(id) { $0.isPinned.toggle() }
        if let pin = actions.arrangedSubviews.first as? NSButton {
            let label = note.isPinned ? "Pin note" : "Unpin note"
            pin.image = NSImage(systemSymbolName: note.isPinned ? "pin" : "pin.fill", accessibilityDescription: label)
            pin.toolTip = label
            pin.setAccessibilityLabel(label)
        }
    }
    @objc private func addItem() {
        guard let id = editingID else { return }
        let item = QuickNote.Item()
        store.update(id) { $0.items.append(item) }
        addItemRow(item)
        if let row = content.arrangedSubviews.last as? NSStackView,
           let field = row.arrangedSubviews.first(where: { $0 is NotesTextField }) {
            window?.makeFirstResponder(field)
            scroll.contentView.scrollToVisible(row.frame)
        }
    }
    @objc private func checkItem(_ sender: NotesButton) {
        guard let id = editingID, let itemID = sender.itemID else { return }
        store.update(id) { note in
            if let index = note.items.firstIndex(where: { $0.id == itemID }) { note.items[index].isChecked = sender.state == .on }
        }
    }
    @objc private func removeItem(_ sender: NotesButton) {
        guard let id = editingID, let itemID = sender.itemID, let row = sender.superview else { return }
        if let field = row.subviews.compactMap({ $0 as? NotesTextField }).first,
           window?.firstResponder === field.currentEditor() { window?.makeFirstResponder(nil) }
        store.update(id) { $0.items.removeAll { $0.id == itemID } }
        content.removeArrangedSubview(row)
        row.removeFromSuperview()
    }
    private func updateStatus() {
        guard loaded else { return }
        switch store.saveState {
        case .saved: status.stringValue = "Saved"; status.textColor = .secondaryLabelColor
        case .pending: status.stringValue = "Saving…"; status.textColor = .secondaryLabelColor
        case .failed: status.stringValue = "Save failed — changes kept in memory"; status.textColor = .systemRed
        }
    }
}

private final class NotesButton: NSButton {
    var noteID: UUID?
    var itemID: UUID?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class NotesTextField: NSTextField {
    var itemID: UUID?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class NotesTextView: NSTextView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
