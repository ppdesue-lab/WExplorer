import AppKit

@MainActor
final class BrowserViewController: NSViewController {
    private enum ToolbarID {
        static let back = NSToolbarItem.Identifier("back")
        static let forward = NSToolbarItem.Identifier("forward")
        static let up = NSToolbarItem.Identifier("up")
        static let refresh = NSToolbarItem.Identifier("refresh")
        static let address = NSToolbarItem.Identifier("address")
        static let search = NSToolbarItem.Identifier("search")
    }

    private let service = DirectoryService()
    private let searchService = DirectorySearchService()
    private let operationService = FileOperationService()
    private let recentDirectoriesStore = RecentDirectoriesStore()
    private let session: WindowSession
    private var loadTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var directoryItems: [FileSystemItem] = []
    private var items: [FileSystemItem] = []
    private var skippedItemCount = 0
    private var sorter = FileItemSorter()
    private var iconCache: [String: NSImage] = [:]

    private let splitView = NSSplitView()
    private let sidebar = NSOutlineView()
    private let tableView = BrowserTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let addressField = NSTextField()
    private let searchField = NSSearchField()
    private var backItem: NSToolbarItem?
    private var forwardItem: NSToolbarItem?
    private var upItem: NSToolbarItem?

    private lazy var sidebarRoots: [SidebarNode] = makeSidebarRoots()
    private lazy var recentDirectoriesRoot = sidebarRoots.first { $0.title == "最近目录" }

    var currentURL: URL { session.currentURL }

    init(initialURL: URL) {
        session = WindowSession(initialURL: initialURL)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = NSView()
        configureSplitView()
        configureSidebar()
        configureContent()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        for root in sidebarRoots where root.isSection {
            sidebar.expandItem(root)
        }
        loadCurrentDirectory()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 {
            openSelection()
            return
        }
        if event.keyCode == 51 {
            navigateUp()
            return
        }
        super.keyDown(with: event)
    }

    private func configureSplitView() {
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        view.addSubview(splitView)
        NSLayoutConstraint.activate([
            splitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: view.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func configureSidebar() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.documentView = sidebar
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        sidebar.addTableColumn(column)
        sidebar.outlineTableColumn = column
        sidebar.headerView = nil
        sidebar.rowSizeStyle = .medium
        sidebar.style = .sourceList
        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.target = self
        sidebar.action = #selector(sidebarSelectionChanged)

        let container = NSView()
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            container.widthAnchor.constraint(equalToConstant: 220)
        ])
        splitView.addArrangedSubview(container)
    }

    private func configureContent() {
        let content = NSView()
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tableView

        let columns: [(String, String, CGFloat)] = [
            ("name", "名称", 430),
            ("modificationDate", "修改日期", 190),
            ("type", "类型", 150),
            ("size", "大小", 120)
        ]
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = id == "name" ? 180 : 80
            column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            tableView.addTableColumn(column)
        }
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.rowSizeStyle = .medium
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(openSelection)
        tableView.onOpen = { [weak self] in self?.openSelection() }
        tableView.onNavigateUp = { [weak self] in self?.navigateUp() }
        tableView.onRename = { [weak self] in self?.renameSelectedItem() }
        tableView.contextMenuProvider = { [weak self] row in self?.makeContextMenu(clickedRow: row) }

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 12)

        content.addSubview(scroll)
        content.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -5),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -5),
            statusLabel.heightAnchor.constraint(equalToConstant: 20)
        ])
        splitView.addArrangedSubview(content)
    }

    private func makeSidebarRoots() -> [SidebarNode] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let favorites = [
            SidebarNode(title: "个人目录", url: home, symbolName: "house"),
            SidebarNode(title: "桌面", url: home.appendingPathComponent("Desktop"), symbolName: "desktopcomputer"),
            SidebarNode(title: "下载", url: home.appendingPathComponent("Downloads"), symbolName: "arrow.down.circle"),
            SidebarNode(title: "文稿", url: home.appendingPathComponent("Documents"), symbolName: "doc"),
            SidebarNode(title: "图片", url: home.appendingPathComponent("Pictures"), symbolName: "photo")
        ]
        return [
            SidebarNode(title: "收藏夹", url: home, symbolName: "star", isSection: true, children: favorites),
            SidebarNode(title: "磁盘", url: URL(fileURLWithPath: "/"), symbolName: "internaldrive", isSection: true, children: [
                SidebarNode(title: fm.displayName(atPath: "/"), url: URL(fileURLWithPath: "/"), symbolName: "internaldrive")
            ]),
            SidebarNode(title: "最近目录", url: home, symbolName: "clock", isSection: true, children: makeRecentDirectoryNodes())
        ]
    }

    private func makeRecentDirectoryNodes() -> [SidebarNode] {
        recentDirectoriesStore.directories.compactMap { url in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                return nil
            }
            return SidebarNode(
                title: FileManager.default.displayName(atPath: url.path),
                url: url,
                symbolName: "folder"
            )
        }
    }

    private func updateRecentDirectories() {
        recentDirectoriesStore.record(currentURL)
        recentDirectoriesRoot?.children = makeRecentDirectoryNodes()
        if let recentDirectoriesRoot {
            sidebar.reloadItem(recentDirectoriesRoot, reloadChildren: true)
            sidebar.expandItem(recentDirectoriesRoot)
        }
    }

    private func loadSidebarChildren(for node: SidebarNode) {
        guard node.children == nil, !node.isLoading else { return }
        node.isLoading = true
        Task { [weak self, weak node] in
            guard let self, let node else { return }
            defer { node.isLoading = false }
            do {
                let result = try await service.contents(of: node.url)
                guard !Task.isCancelled else { return }
                node.children = result.items
                    .filter { $0.isDirectory && !$0.isPackage && !$0.isSymbolicLink }
                    .map { SidebarNode(title: $0.name, url: $0.url, symbolName: "folder") }
                sidebar.reloadItem(node, reloadChildren: true)
                sidebar.expandItem(node)
            } catch {
                node.children = []
                sidebar.reloadItem(node, reloadChildren: true)
                statusLabel.stringValue = "无法展开 \(node.title)：\(error.localizedDescription)"
            }
        }
    }

    private func loadCurrentDirectory(restoring entry: WindowSession.HistoryEntry? = nil) {
        loadTask?.cancel()
        searchTask?.cancel()
        updateRecentDirectories()
        addressField.stringValue = currentURL.path
        statusLabel.stringValue = "正在读取…"
        updateNavigationItems()

        let url = currentURL
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await service.contents(of: url)
                guard !Task.isCancelled, url == currentURL else { return }
                directoryItems = sorter.sort(result.items)
                skippedItemCount = result.skippedCount
                updateSearchResults()
                restoreSelection(entry?.selectedIdentifiers ?? [])
            } catch is CancellationError {
            } catch {
                guard url == currentURL else { return }
                directoryItems = []
                items = []
                tableView.reloadData()
                statusLabel.stringValue = "无法读取：\(error.localizedDescription)"
                presentError(title: "无法打开目录", error: error)
            }
        }
    }

    private func updateSearchResults() {
        searchTask?.cancel()
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            items = directoryItems
            tableView.reloadData()
            let skippedSuffix = skippedItemCount > 0 ? "，跳过 \(skippedItemCount) 项" : ""
            statusLabel.stringValue = "\(items.count) 个项目\(skippedSuffix)"
            return
        }

        items = []
        tableView.reloadData()
        statusLabel.stringValue = "正在搜索 \(query)…"
        let root = currentURL
        searchTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                let result = try await searchService.search(in: root, pattern: query)
                guard !Task.isCancelled,
                      root == currentURL,
                      query == searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                items = sorter.sort(result.items)
                tableView.reloadData()
                let skippedSuffix = result.skippedCount > 0 ? "，跳过 \(result.skippedCount) 项" : ""
                statusLabel.stringValue = "找到 \(items.count) 个项目\(skippedSuffix)"
            } catch is CancellationError {
            } catch {
                guard root == currentURL else { return }
                items = []
                tableView.reloadData()
                statusLabel.stringValue = "搜索失败：\(error.localizedDescription)"
            }
        }
    }

    private func currentHistoryEntry() -> WindowSession.HistoryEntry {
        let ids = Set(tableView.selectedRowIndexes.compactMap { index in
            items.indices.contains(index) ? items[index].fileIdentifier : nil
        })
        return .init(url: currentURL, selectedIdentifiers: ids)
    }

    private func restoreSelection(_ identifiers: Set<String>) {
        let indexes = IndexSet(items.indices.filter {
            identifiers.contains(items[$0].fileIdentifier) || identifiers.contains(items[$0].url.standardizedFileURL.path)
        })
        tableView.selectRowIndexes(indexes, byExtendingSelection: false)
        if let first = indexes.first { tableView.scrollRowToVisible(first) }
    }

    private func navigate(to url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            presentMessage(title: "路径不存在", message: url.path)
            return
        }
        if isDirectory.boolValue {
            session.navigate(to: url, currentState: currentHistoryEntry())
            loadCurrentDirectory()
        } else {
            let parent = url.deletingLastPathComponent()
            session.navigate(to: parent, currentState: currentHistoryEntry())
            loadCurrentDirectory(restoring: .init(url: parent, selectedIdentifiers: [url.standardizedFileURL.path]))
        }
    }

    @objc func goBack() {
        guard let entry = session.goBack(currentState: currentHistoryEntry()) else { return }
        loadCurrentDirectory(restoring: entry)
    }

    @objc func goForward() {
        guard let entry = session.goForward(currentState: currentHistoryEntry()) else { return }
        loadCurrentDirectory(restoring: entry)
    }

    @objc func navigateUp() {
        guard session.canGoUp else { return }
        let leaving = currentURL
        let parent = currentURL.deletingLastPathComponent()
        session.navigate(to: parent, currentState: currentHistoryEntry())
        loadCurrentDirectory(restoring: .init(url: parent, selectedIdentifiers: [leaving.standardizedFileURL.path]))
    }

    @objc func refresh() { loadCurrentDirectory(restoring: currentHistoryEntry()) }

    @objc func focusAddressBar() {
        view.window?.makeFirstResponder(addressField)
        addressField.currentEditor()?.selectAll(nil)
    }

    @objc private func addressSubmitted() {
        var path = addressField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "~" || path.hasPrefix("~/") {
            path.replaceSubrange(path.startIndex...path.startIndex, with: FileManager.default.homeDirectoryForCurrentUser.path)
        }
        guard path.hasPrefix("/") else {
            presentMessage(title: "路径格式错误", message: "请输入绝对 POSIX 路径。")
            addressField.stringValue = currentURL.path
            return
        }
        navigate(to: URL(fileURLWithPath: path).standardizedFileURL)
    }

    @objc private func sidebarSelectionChanged() {
        let row = sidebar.selectedRow
        guard row >= 0, let node = sidebar.item(atRow: row) as? SidebarNode, !node.isSection else { return }
        navigate(to: node.url)
    }

    @objc private func openSelection() {
        guard tableView.clickedRow >= 0 || tableView.selectedRow >= 0 else { return }
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard items.indices.contains(row) else { return }
        let item = items[row]
        if item.isDirectory && !item.isPackage {
            navigate(to: item.url)
        } else if !NSWorkspace.shared.open(item.url) {
            presentMessage(title: "无法打开", message: "系统中没有可用于打开此项目的应用。")
        }
    }

    private func selectedItems() -> [FileSystemItem] {
        tableView.selectedRowIndexes.compactMap { index in
            items.indices.contains(index) ? items[index] : nil
        }
    }

    private func makeContextMenu(clickedRow: Int) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if clickedRow >= 0 {
            menu.addItem(menuItem("打开", action: #selector(openSelectedItems), enabled: !selectedItems().isEmpty))
            menu.addItem(menuItem("在 Terminal 中打开", action: #selector(openSelectionInTerminal), enabled: !selectedItems().isEmpty))
            menu.addItem(menuItem("重命名", action: #selector(renameSelectedItem), enabled: selectedItems().count == 1))
            menu.addItem(.separator())
            menu.addItem(menuItem("剪切", action: #selector(cutSelectedItems), enabled: !selectedItems().isEmpty))
            menu.addItem(menuItem("复制", action: #selector(copySelectedItems), enabled: !selectedItems().isEmpty))
            menu.addItem(menuItem("复制路径", action: #selector(copySelectedPaths), enabled: !selectedItems().isEmpty))
            menu.addItem(.separator())
            menu.addItem(menuItem("删除", action: #selector(deleteSelectedItems), enabled: !selectedItems().isEmpty))
            menu.addItem(menuItem("永久删除", action: #selector(permanentlyDeleteSelectedItems), enabled: !selectedItems().isEmpty))
            menu.addItem(.separator())
            menu.addItem(menuItem("属性", action: #selector(showSelectionProperties), enabled: !selectedItems().isEmpty))
        } else {
            menu.addItem(menuItem("刷新", action: #selector(refresh), enabled: true))
            menu.addItem(menuItem("粘贴", action: #selector(pasteItems), enabled: FileClipboard.shared.snapshot != nil))
            menu.addItem(menuItem("在 Terminal 中打开", action: #selector(openCurrentDirectoryInTerminal), enabled: true))
            menu.addItem(.separator())
            menu.addItem(menuItem("复制路径", action: #selector(copyCurrentDirectoryPath), enabled: true))
            menu.addItem(menuItem("属性", action: #selector(showCurrentDirectoryProperties), enabled: true))
        }
        return menu
    }

    @objc private func renameSelectedItem() {
        guard selectedItems().count == 1, let source = selectedItems().first else { return }
        Task { [weak self] in
            guard let self, let newName = await promptForNewName(currentName: source.name) else { return }
            do {
                let destination = try await operationService.rename(source.url, to: newName)
                loadCurrentDirectory(restoring: .init(
                    url: currentURL,
                    selectedIdentifiers: [destination.standardizedFileURL.path]
                ))
                statusLabel.stringValue = "已重命名为 \(destination.lastPathComponent)"
            } catch {
                presentError(title: "无法重命名", error: error)
            }
        }
    }

    private func promptForNewName(currentName: String) async -> String? {
        guard let window = view.window else { return nil }
        let alert = NSAlert()
        alert.messageText = "重命名"
        alert.informativeText = "请输入新的名称："
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(string: currentName)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        let response = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            alert.window.makeFirstResponder(field)
            let baseName = (currentName as NSString).deletingPathExtension
            let selectionLength = (currentName as NSString).pathExtension.isEmpty ? currentName.utf16.count : baseName.utf16.count
            field.currentEditor()?.selectedRange = NSRange(
                location: 0,
                length: selectionLength
            )
        }
        guard response == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    @objc private func copySelectedItems() {
        let urls = selectedItems().map(\.url)
        FileClipboard.shared.store(urls, operation: .copy)
        statusLabel.stringValue = "已复制 \(urls.count) 个项目"
    }

    @objc private func cutSelectedItems() {
        let urls = selectedItems().map(\.url)
        FileClipboard.shared.store(urls, operation: .cut)
        statusLabel.stringValue = "已剪切 \(urls.count) 个项目"
    }

    private enum CollisionChoice {
        case overwrite
        case skip
        case keepBoth
        case cancel
    }

    @objc private func pasteItems() {
        guard let snapshot = FileClipboard.shared.snapshot else { return }
        let destinationDirectory = currentURL
        statusLabel.stringValue = "正在粘贴…"
        Task { [weak self] in
            guard let self else { return }
            var completed = 0
            var failures: [(URL, Error)] = []
            var cancelled = false

            for source in snapshot.urls {
                if cancelled { break }
                var destination = destinationDirectory.appendingPathComponent(source.lastPathComponent)
                var overwrite = false

                if FileManager.default.fileExists(atPath: destination.path) {
                    let choice = await collisionChoice(for: source.lastPathComponent)
                    switch choice {
                    case .overwrite:
                        overwrite = true
                    case .skip:
                        continue
                    case .keepBoth:
                        destination = availableCopyDestination(for: destination)
                    case .cancel:
                        cancelled = true
                        continue
                    }
                }

                do {
                    let operation: FileOperationService.Operation = snapshot.operation == .copy ? .copy : .move
                    try await operationService.place(source: source, at: destination, operation: operation, overwrite: overwrite)
                    completed += 1
                } catch {
                    failures.append((source, error))
                }
            }

            if snapshot.operation == .cut && failures.isEmpty && !cancelled {
                FileClipboard.shared.clear()
            }
            refresh()
            if let first = failures.first {
                presentMessage(title: "部分项目粘贴失败", message: "成功 \(completed) 项，失败 \(failures.count) 项。\n\(first.0.path)\n\(first.1.localizedDescription)")
            } else if cancelled {
                statusLabel.stringValue = "粘贴已取消，已完成 \(completed) 项"
            } else {
                statusLabel.stringValue = "已粘贴 \(completed) 个项目"
            }
        }
    }

    private func collisionChoice(for name: String) async -> CollisionChoice {
        guard let window = view.window else { return .cancel }
        let alert = NSAlert()
        alert.messageText = "目标位置已存在同名项目"
        alert.informativeText = name
        alert.addButton(withTitle: "覆盖")
        alert.addButton(withTitle: "跳过")
        alert.addButton(withTitle: "保留两者")
        alert.addButton(withTitle: "取消")
        let response = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
        }
        switch response {
        case .alertFirstButtonReturn: return .overwrite
        case .alertSecondButtonReturn: return .skip
        case .alertThirdButtonReturn: return .keepBoth
        default: return .cancel
        }
    }

    private func availableCopyDestination(for original: URL) -> URL {
        let directory = original.deletingLastPathComponent()
        let ext = original.pathExtension
        let base = ext.isEmpty ? original.lastPathComponent : original.deletingPathExtension().lastPathComponent
        var index = 1
        while true {
            let suffix = index == 1 ? " - Copy" : " - Copy (\(index))"
            let name = ext.isEmpty ? "\(base)\(suffix)" : "\(base)\(suffix).\(ext)"
            let candidate = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }

    @objc private func deleteSelectedItems() {
        let urls = selectedItems().map(\.url)
        guard !urls.isEmpty else { return }
        confirmDeletion(title: "将项目移入废纸篓？", message: "共 \(urls.count) 个项目，可从废纸篓恢复。", destructiveTitle: "删除") { [weak self] in
            guard let self else { return }
            Task {
                statusLabel.stringValue = "正在移入废纸篓…"
                let failures = await operationService.moveToTrash(urls)
                refresh()
                reportDeletionResult(total: urls.count, failures: failures, permanent: false)
            }
        }
    }

    @objc private func permanentlyDeleteSelectedItems() {
        let urls = selectedItems().map(\.url)
        guard !urls.isEmpty else { return }
        confirmDeletion(title: "永久删除项目？", message: "共 \(urls.count) 个项目。此操作无法撤销。", destructiveTitle: "永久删除") { [weak self] in
            guard let self else { return }
            Task {
                statusLabel.stringValue = "正在永久删除…"
                let failures = await operationService.permanentlyDelete(urls)
                refresh()
                reportDeletionResult(total: urls.count, failures: failures, permanent: true)
            }
        }
    }

    private func confirmDeletion(title: String, message: String, destructiveTitle: String, action: @escaping () -> Void) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: destructiveTitle)
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { action() }
        }
    }

    private func reportDeletionResult(total: Int, failures: [(URL, Error)], permanent: Bool) {
        if let first = failures.first {
            presentMessage(title: "部分项目删除失败", message: "成功 \(total - failures.count) 项，失败 \(failures.count) 项。\n\(first.0.path)\n\(first.1.localizedDescription)")
        } else {
            statusLabel.stringValue = permanent ? "已永久删除 \(total) 个项目" : "已将 \(total) 个项目移入废纸篓"
        }
    }

    private func menuItem(_ title: String, action: Selector, enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc private func openSelectedItems() {
        let selection = selectedItems()
        guard !selection.isEmpty else { return }
        if selection.count == 1, let item = selection.first, item.isDirectory && !item.isPackage {
            navigate(to: item.url)
            return
        }
        if selection.count > 10 {
            let alert = NSAlert()
            alert.messageText = "打开多个项目？"
            alert.informativeText = "将同时打开 \(selection.count) 个项目。"
            alert.addButton(withTitle: "打开")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for item in selection {
            if item.isDirectory && !item.isPackage {
                continue
            }
            if !NSWorkspace.shared.open(item.url) {
                presentMessage(title: "无法打开", message: item.url.path)
            }
        }
    }

    @objc private func copySelectedPaths() {
        copyPaths(selectedItems().map(\.url))
    }

    @objc private func copyCurrentDirectoryPath() {
        copyPaths([currentURL])
    }

    private func copyPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let text = urls.map(\.path).joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        statusLabel.stringValue = urls.count == 1 ? "路径已复制" : "已复制 \(urls.count) 个路径"
    }

    @objc private func openSelectionInTerminal() {
        guard let item = selectedItems().first else { return }
        let directory = item.isDirectory && !item.isPackage ? item.url : item.url.deletingLastPathComponent()
        openInTerminal(directory)
    }

    @objc private func openCurrentDirectoryInTerminal() {
        openInTerminal(currentURL)
    }

    private func openInTerminal(_ directory: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", "Terminal", directory.path]
        do {
            try process.run()
        } catch {
            presentError(title: "无法打开 Terminal", error: error)
        }
    }

    @objc private func showSelectionProperties() {
        showProperties(for: selectedItems())
    }

    @objc private func showCurrentDirectoryProperties() {
        do {
            showProperties(for: [try FileSystemItem.load(from: currentURL)])
        } catch {
            presentError(title: "无法读取属性", error: error)
        }
    }

    private func showProperties(for selection: [FileSystemItem]) {
        guard !selection.isEmpty, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = selection.count == 1 ? selection[0].name : "\(selection.count) 个项目"
        if selection.count == 1 {
            let item = selection[0]
            let size = item.fileSize.map(Self.sizeFormatter.string) ?? "正在计算或不适用"
            alert.informativeText = "类型：\(item.typeDescription)\n路径：\(item.url.path)\n大小：\(size)"
        } else {
            let knownSize = selection.compactMap(\.fileSize).reduce(0, +)
            alert.informativeText = "路径：\n\(selection.prefix(20).map { $0.url.path }.joined(separator: "\n"))\n\n已知文件大小：\(Self.sizeFormatter.string(fromByteCount: knownSize))"
        }
        alert.addButton(withTitle: "关闭")
        alert.beginSheetModal(for: window)
    }

    private func updateNavigationItems() {
        backItem?.isEnabled = session.canGoBack
        forwardItem?.isEnabled = session.canGoForward
        upItem?.isEnabled = session.canGoUp
    }

    private func presentError(title: String, error: Error) {
        presentMessage(title: title, message: error.localizedDescription)
    }

    private func presentMessage(title: String, message: String) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.beginSheetModal(for: window)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let sizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .binary
        formatter.includesUnit = true
        return formatter
    }()
}

extension BrowserViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, items.indices.contains(row) else { return nil }
        let item = items[row]
        let isNameColumn = tableColumn.identifier.rawValue == "name"
        let id = NSUserInterfaceItemIdentifier("cell-\(tableColumn.identifier.rawValue)")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let icon = NSImageView()
            let label = NSTextField(labelWithString: "")
            icon.translatesAutoresizingMaskIntoConstraints = false
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingMiddle
            if isNameColumn {
                cell.imageView = icon
                cell.addSubview(icon)
            }
            cell.textField = label
            cell.addSubview(label)
            var constraints = [
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ]
            if isNameColumn {
                constraints.append(contentsOf: [
                    icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                    icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 16),
                    icon.heightAnchor.constraint(equalToConstant: 16),
                    label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6)
                ])
            } else {
                constraints.append(label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4))
            }
            NSLayoutConstraint.activate(constraints)
            return cell
        }()

        switch tableColumn.identifier.rawValue {
        case "name":
            cell.textField?.stringValue = item.name
            let icon = iconCache[item.fileIdentifier] ?? {
                let loaded = NSWorkspace.shared.icon(forFile: item.url.path)
                loaded.size = NSSize(width: 16, height: 16)
                iconCache[item.fileIdentifier] = loaded
                return loaded
            }()
            cell.imageView?.image = icon
        case "modificationDate": cell.textField?.stringValue = item.modificationDate.map(Self.dateFormatter.string) ?? ""
        case "type": cell.textField?.stringValue = item.typeDescription
        case "size": cell.textField?.stringValue = item.fileSize.map(Self.sizeFormatter.string) ?? ""
        default: cell.textField?.stringValue = ""
        }
        cell.toolTip = item.url.path
        return cell
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = tableView.sortDescriptors.first,
              let key = descriptor.key,
              let column = FileSortColumn(rawValue: key) else { return }
        sorter = FileItemSorter(column: column, ascending: descriptor.ascending)
        directoryItems = sorter.sort(directoryItems)
        items = sorter.sort(items)
        tableView.reloadData()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let count = tableView.selectedRowIndexes.count
        statusLabel.stringValue = count == 0 ? "\(items.count) 个项目" : "已选择 \(count) 项，共 \(items.count) 个项目"
    }
}

extension BrowserViewController: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? SidebarNode else { return sidebarRoots.count }
        return node.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? SidebarNode, let children = node.children { return children[index] }
        return sidebarRoots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? SidebarNode else { return false }
        if node.isSection { return !(node.children?.isEmpty ?? true) }
        return node.children == nil || !(node.children?.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        guard let node = item as? SidebarNode else { return false }
        if node.children == nil {
            loadSidebarChildren(for: node)
        }
        return true
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? SidebarNode)?.isSection ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("sidebar-cell")
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let image = NSImageView()
            let label = NSTextField(labelWithString: "")
            image.translatesAutoresizingMaskIntoConstraints = false
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.imageView = image
            cell.textField = label
            cell.addSubview(image)
            cell.addSubview(label)
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }()
        cell.textField?.stringValue = node.title
        cell.imageView?.image = node.isSection ? nil : NSImage(systemSymbolName: node.symbolName, accessibilityDescription: nil)
        return cell
    }
}

extension BrowserViewController: NSToolbarDelegate {
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.back, .forward, .up, .refresh, .address, .search, .flexibleSpace]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.back, .forward, .up, .refresh, .address, .flexibleSpace, .search]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        switch identifier {
        case .back:
            item.label = "后退"
            item.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "后退")
            item.target = self
            item.action = #selector(goBack)
            backItem = item
        case .forward:
            item.label = "前进"
            item.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "前进")
            item.target = self
            item.action = #selector(goForward)
            forwardItem = item
        case .up:
            item.label = "上一级"
            item.image = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: "上一级")
            item.target = self
            item.action = #selector(navigateUp)
            upItem = item
        case .refresh:
            item.label = "刷新"
            item.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "刷新")
            item.target = self
            item.action = #selector(refresh)
        case .address:
            addressField.placeholderString = "输入路径"
            addressField.target = self
            addressField.action = #selector(addressSubmitted)
            addressField.translatesAutoresizingMaskIntoConstraints = false
            addressField.widthAnchor.constraint(greaterThanOrEqualToConstant: 420).isActive = true
            item.view = addressField
            item.label = "地址"
        case .search:
            searchField.placeholderString = "搜索"
            searchField.isEnabled = true
            searchField.delegate = self
            searchField.sendsSearchStringImmediately = true
            searchField.widthAnchor.constraint(equalToConstant: 230).isActive = true
            item.view = searchField
            item.label = "搜索"
        default:
            return nil
        }
        updateNavigationItems()
        return item
    }
}

extension BrowserViewController: NSSearchFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        updateSearchResults()
    }
}

private extension NSToolbarItem.Identifier {
    static let back = NSToolbarItem.Identifier("back")
    static let forward = NSToolbarItem.Identifier("forward")
    static let up = NSToolbarItem.Identifier("up")
    static let refresh = NSToolbarItem.Identifier("refresh")
    static let address = NSToolbarItem.Identifier("address")
    static let search = NSToolbarItem.Identifier("search")
}
