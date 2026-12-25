import AppKit

@MainActor
struct ShelfFiles {
    private static let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    private(set) var urls: [URL] = []

    static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: fileOptions)
    }

    mutating func receive(from pasteboard: NSPasteboard) -> Bool {
        guard let candidates = pasteboard.readObjects(forClasses: [NSURL.self], options: Self.fileOptions) as? [URL] else {
            return false
        }
        var accepted = false
        for candidate in candidates where candidate.isFileURL {
            let url = candidate.standardizedFileURL
            guard Self.isAvailable(url) else { continue }
            accepted = true
            if !urls.contains(url) { urls.append(url) }
        }
        return accepted
    }

    func writer(at index: Int) -> NSURL? {
        guard urls.indices.contains(index), Self.isAvailable(urls[index]) else { return nil }
        return urls[index] as NSURL
    }

    mutating func remove(at index: Int) {
        if urls.indices.contains(index) { urls.remove(at: index) }
    }

    private static func isAvailable(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}
