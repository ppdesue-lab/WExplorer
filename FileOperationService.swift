import Foundation

actor FileOperationService {
    struct ArchiveProgress: Sendable {
        enum Phase: String, Sendable {
            case preparing = "正在准备文件"
            case compressing = "正在写入 ZIP"
            case completed = "压缩完成"
        }

        let phase: Phase
        let fraction: Double
        let processedBytes: Int64
        let totalBytes: Int64
    }

    struct ZipEntry: Sendable {
        let path: String
        let uncompressedSize: Int64
        let date: Date?
    }

    enum ArchiveError: LocalizedError {
        case creationFailed

        var errorDescription: String? { "无法创建 ZIP 压缩文件。" }
    }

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

    enum NewItemKind: Sendable {
        case folder
        case textDocument

        var baseName: String {
            switch self {
            case .folder: return "新建文件夹"
            case .textDocument: return "新建文本文档"
            }
        }

        var pathExtension: String {
            switch self {
            case .folder: return ""
            case .textDocument: return "txt"
            }
        }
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

    func createItem(in directory: URL, kind: NewItemKind) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            var index = 1
            var destination: URL
            repeat {
                let suffix = index == 1 ? "" : " (\(index))"
                let name = kind.pathExtension.isEmpty
                    ? "\(kind.baseName)\(suffix)"
                    : "\(kind.baseName)\(suffix).\(kind.pathExtension)"
                destination = directory.appendingPathComponent(name)
                index += 1
            } while fileManager.fileExists(atPath: destination.path)

            switch kind {
            case .folder:
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: false)
            case .textDocument:
                guard fileManager.createFile(atPath: destination.path, contents: Data()) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            return destination
        }.value
    }

    func compressToZip(
        _ sources: [URL],
        in destinationDirectory: URL,
        progress: @escaping @Sendable (ArchiveProgress) -> Void = { _ in }
    ) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard !sources.isEmpty else { throw ArchiveError.creationFailed }
            let fileManager = FileManager.default
            let totalBytes = max(sources.reduce(Int64(0)) { $0 + archiveItemSize(at: $1) }, 1)
            progress(.init(phase: .preparing, fraction: 0, processedBytes: 0, totalBytes: totalBytes))
            let temporaryDirectory = fileManager.temporaryDirectory
                .appendingPathComponent("WExplorerArchive-\(UUID().uuidString)")
            try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
            defer { try? fileManager.removeItem(at: temporaryDirectory) }

            for source in sources {
                try Task.checkCancellation()
                var destination = temporaryDirectory.appendingPathComponent(source.lastPathComponent)
                var index = 2
                while fileManager.fileExists(atPath: destination.path) {
                    let ext = source.pathExtension
                    let base = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
                    let name = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
                    destination = temporaryDirectory.appendingPathComponent(name)
                    index += 1
                }
                let copyProcess = Process()
                copyProcess.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                copyProcess.arguments = [source.path, destination.path]
                try copyProcess.run()
                while copyProcess.isRunning {
                    if Task.isCancelled {
                        copyProcess.terminate()
                        throw CancellationError()
                    }
                    let copiedBytes = archiveItemSize(at: temporaryDirectory)
                    progress(.init(
                        phase: .preparing,
                        fraction: min(Double(copiedBytes) / Double(totalBytes) * 0.45, 0.45),
                        processedBytes: min(copiedBytes, totalBytes),
                        totalBytes: totalBytes
                    ))
                    try await Task.sleep(for: .milliseconds(200))
                }
                guard copyProcess.terminationStatus == 0 else { throw ArchiveError.creationFailed }
            }

            let baseName: String
            if sources.count == 1 {
                let sourceName = sources[0].lastPathComponent
                baseName = sources[0].pathExtension.isEmpty
                    ? sourceName
                    : sources[0].deletingPathExtension().lastPathComponent
            } else {
                baseName = "压缩文件"
            }
            var archive = destinationDirectory.appendingPathComponent("\(baseName).zip")
            var index = 2
            while fileManager.fileExists(atPath: archive.path) {
                archive = destinationDirectory.appendingPathComponent("\(baseName) (\(index)).zip")
                index += 1
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", temporaryDirectory.path, archive.path]
            try process.run()
            while process.isRunning {
                if Task.isCancelled {
                    process.terminate()
                    try? fileManager.removeItem(at: archive)
                    throw CancellationError()
                }
                let archiveBytes = archiveItemSize(at: archive)
                let estimatedFraction = 0.45 + min(Double(archiveBytes) / Double(totalBytes) * 0.5, 0.5)
                progress(.init(
                    phase: .compressing,
                    fraction: estimatedFraction,
                    processedBytes: min(archiveBytes, totalBytes),
                    totalBytes: totalBytes
                ))
                try await Task.sleep(for: .milliseconds(200))
            }
            guard process.terminationStatus == 0 else {
                try? fileManager.removeItem(at: archive)
                throw ArchiveError.creationFailed
            }
            progress(.init(phase: .completed, fraction: 1, processedBytes: totalBytes, totalBytes: totalBytes))
            return archive
        }.value
    }

    func zipEntries(in archive: URL) async throws -> [ZipEntry] {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            process.arguments = ["-l", archive.path]
            process.standardOutput = output
            process.standardError = Pipe()
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let listing = String(data: data, encoding: .utf8) else {
                throw ArchiveError.creationFailed
            }
            let expression = try NSRegularExpression(
                pattern: #"^\s*(\d+)\s+(\d{2}-\d{2}-\d{4})\s+(\d{2}:\d{2})\s+(.+)$"#
            )
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MM-dd-yyyy HH:mm"

            return listing.split(whereSeparator: \.isNewline).compactMap { line -> ZipEntry? in
                let text = String(line)
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                guard let match = expression.firstMatch(in: text, range: range), match.numberOfRanges == 5,
                      let sizeRange = Range(match.range(at: 1), in: text),
                      let dateRange = Range(match.range(at: 2), in: text),
                      let timeRange = Range(match.range(at: 3), in: text),
                      let pathRange = Range(match.range(at: 4), in: text),
                      let size = Int64(text[sizeRange]) else { return nil }
                let date = formatter.date(from: "\(text[dateRange]) \(text[timeRange])")
                return ZipEntry(path: String(text[pathRange]), uncompressedSize: size, date: date)
            }
        }.value
    }

    func extractZip(_ archive: URL, to destination: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", archive.path, destination.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw ArchiveError.creationFailed }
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

private func archiveItemSize(at url: URL) -> Int64 {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
    if let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true {
        return Int64(values.fileSize ?? 0)
    }
    guard let enumerator = FileManager.default.enumerator(
        at: url,
        includingPropertiesForKeys: Array(keys),
        options: [.skipsHiddenFiles, .skipsPackageDescendants]
    ) else { return 0 }
    var total: Int64 = 0
    for case let itemURL as URL in enumerator {
        if let values = try? itemURL.resourceValues(forKeys: keys), values.isRegularFile == true {
            total += Int64(values.fileSize ?? 0)
        }
    }
    return total
}
