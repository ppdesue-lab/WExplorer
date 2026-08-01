import Foundation

actor FileOperationService {
    enum RenameError: LocalizedError {
        case invalidName
        case destinationExists

        var errorDescription: String? {
            switch self {
            case .invalidName: return "名称不能为空，且不能包含“/”或“:”。"
            case .destinationExists: return "当前位置已经存在同名项目。"
            }
        }
    }

    enum Operation: Sendable {
        case copy
        case move
    }

    func place(source: URL, at destination: URL, operation: Operation, overwrite: Bool) async throws {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager()
            if source.standardizedFileURL == destination.standardizedFileURL {
                return
            }

            if !overwrite {
                switch operation {
                case .copy:
                    try fileManager.copyItem(at: source, to: destination)
                case .move:
                    try fileManager.moveItem(at: source, to: destination)
                }
                return
            }

            let temporary = destination.deletingLastPathComponent()
                .appendingPathComponent(".wexplorer-replace-\(UUID().uuidString)")
            do {
                try fileManager.copyItem(at: source, to: temporary)
                _ = try fileManager.replaceItemAt(destination, withItemAt: temporary)
                if operation == .move {
                    try fileManager.removeItem(at: source)
                }
            } catch {
                try? fileManager.removeItem(at: temporary)
                throw error
            }
        }.value
    }

    func rename(_ source: URL, to newName: String) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard !newName.isEmpty, newName != ".", newName != "..",
                  !newName.contains("/"), !newName.contains(":") else {
                throw RenameError.invalidName
            }

            let destination = source.deletingLastPathComponent().appendingPathComponent(newName)
            guard destination.standardizedFileURL != source.standardizedFileURL else { return source }
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw RenameError.destinationExists
            }
            try FileManager.default.moveItem(at: source, to: destination)
            return destination
        }.value
    }

    func moveToTrash(_ urls: [URL]) async -> [(URL, Error)] {
        await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager()
            var failures: [(URL, Error)] = []
            for url in urls {
                do {
                    try Task.checkCancellation()
                    var result: NSURL?
                    try fileManager.trashItem(at: url, resultingItemURL: &result)
                } catch {
                    failures.append((url, error))
                }
            }
            return failures
        }.value
    }

    func permanentlyDelete(_ urls: [URL]) async -> [(URL, Error)] {
        await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager()
            var failures: [(URL, Error)] = []
            for url in urls {
                do {
                    try Task.checkCancellation()
                    try fileManager.removeItem(at: url)
                } catch {
                    failures.append((url, error))
                }
            }
            return failures
        }.value
    }
}
