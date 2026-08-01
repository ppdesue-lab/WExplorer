import Foundation

@MainActor
final class WindowSession {
    struct HistoryEntry {
        let url: URL
        var selectedIdentifiers: Set<String> = []
        var scrollOffset: Double = 0
    }

    private(set) var currentURL: URL
    private(set) var backStack: [HistoryEntry] = []
    private(set) var forwardStack: [HistoryEntry] = []

    init(initialURL: URL) {
        currentURL = initialURL.standardizedFileURL
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { currentURL.path != "/" }

    func navigate(to url: URL, currentState: HistoryEntry? = nil) {
        let destination = url.standardizedFileURL
        guard destination != currentURL else { return }
        backStack.append(currentState ?? HistoryEntry(url: currentURL))
        currentURL = destination
        forwardStack.removeAll()
    }

    func goBack(currentState: HistoryEntry? = nil) -> HistoryEntry? {
        guard let target = backStack.popLast() else { return nil }
        forwardStack.append(currentState ?? HistoryEntry(url: currentURL))
        currentURL = target.url
        return target
    }

    func goForward(currentState: HistoryEntry? = nil) -> HistoryEntry? {
        guard let target = forwardStack.popLast() else { return nil }
        backStack.append(currentState ?? HistoryEntry(url: currentURL))
        currentURL = target.url
        return target
    }
}
