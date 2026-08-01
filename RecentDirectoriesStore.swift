import Foundation

struct RecentDirectoriesStore {
    static let maximumCount = 5

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "recentDirectories") {
        self.defaults = defaults
        self.key = key
    }

    var directories: [URL] {
        (defaults.stringArray(forKey: key) ?? []).map {
            URL(fileURLWithPath: $0).standardizedFileURL
        }
    }

    func record(_ url: URL) {
        let directory = url.standardizedFileURL
        var paths = directories
            .map(\.path)
            .filter { $0 != directory.path }
        paths.insert(directory.path, at: 0)
        defaults.set(Array(paths.prefix(Self.maximumCount)), forKey: key)
    }
}
