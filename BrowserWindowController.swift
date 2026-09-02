import AppKit

@MainActor
final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    private let browserViewController: BrowserViewController

    var currentURL: URL { browserViewController.currentURL }

    init(initialURL: URL? = nil, initialSelectionURL: URL? = nil) {
        let savedPath = UserDefaults.standard.string(forKey: "lastDirectory")
        let startingURL = initialURL
            ?? savedPath.map(URL.init(fileURLWithPath:))
            ?? FileManager.default.homeDirectoryForCurrentUser
        browserViewController = BrowserViewController(
            initialURL: startingURL,
            initialSelectionURL: initialSelectionURL
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "WExplorer"
        window.minSize = NSSize(width: 800, height: 600)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentViewController = browserViewController
        window.setFrameAutosaveName("WExplorerMainWindow")
        window.center()

        super.init(window: window)
        window.delegate = self
        configureToolbar(for: window)
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(browserViewController.currentURL.path, forKey: "lastDirectory")
        onClose?()
    }

    private func configureToolbar(for window: NSWindow) {
        let toolbar = NSToolbar(identifier: "BrowserToolbar")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = browserViewController
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
    }
}
