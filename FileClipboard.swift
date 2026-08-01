import Foundation

enum FileClipboardOperation: Sendable {
    case copy
    case cut
}

struct FileClipboardSnapshot: Sendable {
    let urls: [URL]
    let operation: FileClipboardOperation
}

@MainActor
final class FileClipboard {
    static let shared = FileClipboard()

    private(set) var snapshot: FileClipboardSnapshot?

    private init() {}

    func store(_ urls: [URL], operation: FileClipboardOperation) {
        snapshot = urls.isEmpty ? nil : FileClipboardSnapshot(urls: urls, operation: operation)
    }

    func clear() {
        snapshot = nil
    }
}
