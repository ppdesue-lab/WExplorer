import Foundation

actor DirectorySearchService {
    struct Result: Sendable {
        let items: [FileSystemItem]
        let skippedCount: Int
    }

    func search(in directory: URL, pattern: String) async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            let keys: [URLResourceKey] = [
                .nameKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
                .isHiddenKey, .fileSizeKey, .contentModificationDateKey,
                .fileResourceIdentifierKey
            ]
            var skipped = 0
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    skipped += 1
                    return true
                }
            ) else {
                return Result(items: [], skippedCount: 0)
            }

            var matches: [FileSystemItem] = []
            for case let url as URL in enumerator {
                try Task.checkCancellation()
                do {
                    let item = try FileSystemItem.load(from: url)
                    if item.isSymbolicLink && item.isDirectory {
                        enumerator.skipDescendants()
                    }
                    if GlobMatcher.matches(item.name, pattern: pattern) {
                        matches.append(item)
                    }
                } catch {
                    skipped += 1
                }
            }
            return Result(items: matches, skippedCount: skipped)
        }.value
    }
}

enum GlobMatcher {
    static func matches(_ value: String, pattern: String) -> Bool {
        let hasWildcard = pattern.contains("*") || pattern.contains("?")
        let effectivePattern = hasWildcard ? pattern : "*\(pattern)*"
        var expression = "^"

        for character in effectivePattern {
            switch character {
            case "*": expression += ".*"
            case "?": expression += "."
            default: expression += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        expression += "$"

        return value.range(of: expression, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
