import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windows: [BrowserWindowController] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.servicesProvider = self
        installMainMenu()
        openWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        openURLs(urls)
    }

    func application(_ application: NSApplication, openFile filename: String) -> Bool {
        openURLs([URL(fileURLWithPath: filename)])
        return true
    }

    func application(_ application: NSApplication, openUrls urls: [URL]) {
        openURLs(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openWindow() }
        return true
    }

    @objc private func openWindow() {
        let inheritedURL = (NSApp.keyWindow?.windowController as? BrowserWindowController)?.currentURL
            ?? windows.first(where: { $0.window?.isVisible == true })?.currentURL
        createWindow(initialURL: inheritedURL, initialSelectionURL: nil)
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: "WExplorer")
        let item = NSMenuItem(title: "创建新窗口", action: #selector(openWindow), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    private func createWindow(initialURL: URL?, initialSelectionURL: URL?) {
        let controller = BrowserWindowController(
            initialURL: initialURL,
            initialSelectionURL: initialSelectionURL
        )
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.windows.removeAll { $0 === controller }
        }
        windows.append(controller)
        controller.showWindow(nil)
    }

    private func openURLs(_ urls: [URL]) {
        var opened = false
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                createWindow(initialURL: url.standardizedFileURL, initialSelectionURL: nil)
            } else {
                createWindow(
                    initialURL: url.deletingLastPathComponent().standardizedFileURL,
                    initialSelectionURL: url.standardizedFileURL
                )
            }
            opened = true
        }
        if opened { NSApp.activate(ignoringOtherApps: true) }
    }

    @objc func openInWExplorer(_ pasteboard: NSPasteboard, userData: String?, error: UnsafeMutablePointer<NSString?>) {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL]) ?? []
        guard !urls.isEmpty else {
            error.pointee = "没有收到可打开的文件或目录。" as NSString
            return
        }
        openURLs(urls)
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "WExplorer")
        appMenu.addItem(withTitle: "关于 WExplorer", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 WExplorer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        let newWindow = NSMenuItem(title: "新建窗口", action: #selector(openWindow), keyEquivalent: "n")
        newWindow.target = self
        newWindow.keyEquivalentModifierMask = .command
        fileMenu.addItem(newWindow)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(commandItem("撤销", action: #selector(UndoManager.undo), key: "z", modifiers: .command))
        editMenu.addItem(commandItem("重做", action: #selector(UndoManager.redo), key: "Z", modifiers: [.command, .shift]))
        editMenu.addItem(.separator())
        editMenu.addItem(commandItem("剪切", action: #selector(NSText.cut(_:)), key: "x", modifiers: .command))
        editMenu.addItem(commandItem("复制", action: #selector(NSText.copy(_:)), key: "c", modifiers: .command))
        editMenu.addItem(commandItem("粘贴", action: #selector(NSText.paste(_:)), key: "v", modifiers: .command))
        editMenu.addItem(commandItem("全选", action: #selector(NSText.selectAll(_:)), key: "a", modifiers: .command))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "显示")
        viewMenu.addItem(commandItem("后退", action: #selector(BrowserViewController.goBack), key: String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)), modifiers: .option))
        viewMenu.addItem(commandItem("前进", action: #selector(BrowserViewController.goForward), key: String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)), modifiers: .option))
        viewMenu.addItem(commandItem("上一级", action: #selector(BrowserViewController.navigateUp), key: String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)), modifiers: .option))
        viewMenu.addItem(commandItem("刷新", action: #selector(BrowserViewController.refresh), key: String(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: []))
        viewMenu.addItem(.separator())
        viewMenu.addItem(commandItem("聚焦地址栏", action: #selector(BrowserViewController.focusAddressBar), key: "l", modifiers: .control))
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(commandItem("显示所有窗口", action: #selector(NSApplication.arrangeInFront(_:)), key: "", modifiers: []))
        windowMenu.addItem(commandItem("关闭窗口", action: #selector(NSWindow.performClose(_:)), key: "w", modifiers: .command))
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        let helpItem = NSMenuItem()
        helpItem.submenu = NSMenu(title: "帮助")
        mainMenu.addItem(helpItem)

        NSApp.mainMenu = mainMenu
    }

    private func commandItem(_ title: String, action: Selector, key: String, modifiers: NSEvent.ModifierFlags) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
