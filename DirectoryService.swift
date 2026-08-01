import Foundation

actor DirectoryService {
    struct Result: Sendable {
        let items: [FileSystemItem]
        let skippedCount: Int
    }

    func contents(of directory: URL, showHidden: Bool = false) async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            let keys: [URLResourceKey] = [
                .nameKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
                .isHiddenKey, .fileSizeKey, .contentModificationDateKey,
                .fileResourceIdentifierKey
            ]
            let urls = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: keys,
                options: showHidden ? [] : [.skipsHiddenFiles]
            )

            var items: [FileSystemItem] = []
            var skipped = 0
            items.reserveCapacity(urls.count)
            for url in urls {
                try Task.checkCancellation()
                do {
                    items.append(try FileSystemItem.load(from: url))
                } catch {
                    skipped += 1
                }
            }
            return Result(items: items, skippedCount: skipped)
        }.value
    }
}
