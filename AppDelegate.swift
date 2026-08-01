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
        installMainMenu()
        openWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    @objc private func openWindow() {
        let controller = BrowserWindowController()
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.windows.removeAll { $0 === controller }
        }
        windows.append(controller)
        controller.showWindow(nil)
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
        newWindow.keyEquivalentModifierMask = .control
        fileMenu.addItem(newWindow)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editItem = NSMenuItem()
        editItem.submenu = NSMenu(title: "编辑")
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

        for title in ["窗口", "帮助"] {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            mainMenu.addItem(item)
        }

        NSApp.mainMenu = mainMenu
    }

    private func commandItem(_ title: String, action: Selector, key: String, modifiers: NSEvent.ModifierFlags) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
