import Foundation

struct FileSystemItem: Hashable, Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isSymbolicLink: Bool
    let isPackage: Bool
    let isHidden: Bool
    let fileSize: Int64?
    let modificationDate: Date?
    let fileIdentifier: String

    var typeDescription: String {
        if isPackage { return url.pathExtension.lowercased() == "app" ? "应用" : "包" }
        if isDirectory { return "文件夹" }
        let ext = url.pathExtension
        return ext.isEmpty ? "文件" : "\(ext.uppercased()) 文件"
    }

    static func load(from url: URL) throws -> FileSystemItem {
        let keys: Set<URLResourceKey> = [
            .nameKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
            .isHiddenKey, .fileSizeKey, .contentModificationDateKey,
            .fileResourceIdentifierKey
        ]
        let values = try url.resourceValues(forKeys: keys)
        let identifier = values.fileResourceIdentifier.map(String.init(describing:)) ?? url.standardizedFileURL.path
        return FileSystemItem(
            url: url,
            name: values.name ?? url.lastPathComponent,
            isDirectory: values.isDirectory ?? false,
            isSymbolicLink: values.isSymbolicLink ?? false,
            isPackage: values.isPackage ?? false,
            isHidden: values.isHidden ?? false,
            fileSize: values.isDirectory == true ? nil : values.fileSize.map(Int64.init),
            modificationDate: values.contentModificationDate,
            fileIdentifier: identifier
        )
    }
}

enum FileSortColumn: String, Sendable {
    case name
    case modificationDate
    case type
    case size
}

struct FileItemSorter: Sendable {
    var column: FileSortColumn = .name
    var ascending = true

    func sort(_ items: [FileSystemItem]) -> [FileSystemItem] {
        items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }

            let order: ComparisonResult
            switch column {
            case .name:
                order = Self.compareNames(lhs.name, rhs.name)
            case .modificationDate:
                order = Self.compareOptional(lhs.modificationDate, rhs.modificationDate)
            case .type:
                order = Self.compareNames(lhs.typeDescription, rhs.typeDescription)
            case .size:
                order = Self.compareOptional(lhs.fileSize, rhs.fileSize)
            }

            if order == .orderedSame {
                return Self.compareNames(lhs.url.path, rhs.url.path) == (ascending ? .orderedAscending : .orderedDescending)
            }
            return order == (ascending ? .orderedAscending : .orderedDescending)
        }
    }

    private static func compareNames(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: [.caseInsensitive, .numeric], locale: Locale.current)
    }

    private static func compareOptional<T: Comparable>(_ lhs: T?, _ rhs: T?) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (left?, right?):
            if left == right { return .orderedSame }
            return left < right ? .orderedAscending : .orderedDescending
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedAscending
        case (_, nil): return .orderedDescending
        }
    }
}
