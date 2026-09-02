import AppKit

@MainActor
final class ZipArchiveBrowserController: NSWindowController, NSWindowDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private final class Node {
        let title: String
        var isDirectory: Bool
        var size: Int64?
        var date: Date?
        var children: [Node] = []

        init(title: String, isDirectory: Bool, size: Int64? = nil, date: Date? = nil) {
            self.title = title
            self.isDirectory = isDirectory
            self.size = size
            self.date = date
        }
    }

    private let archiveURL: URL
    private let currentDirectory: URL
    private let service: FileOperationService
    private let outlineView = NSOutlineView()
    private let statusLabel = NSTextField(labelWithString: "正在读取压缩包…")
    private let currentButton = NSButton(title: "解压到当前目录", target: nil, action: nil)
    private let chooseButton = NSButton(title: "解压到…", target: nil, action: nil)
    private let exitButton = NSButton(title: "退出", target: nil, action: nil)
    private var roots: [Node] = []
    private let onExtracted: () -> Void
    var onClose: (() -> Void)?

    init(archiveURL: URL, currentDirectory: URL, service: FileOperationService, onExtracted: @escaping () -> Void) {
        self.archiveURL = archiveURL
        self.currentDirectory = currentDirectory
        self.service = service
        self.onExtracted = onExtracted

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = archiveURL.lastPathComponent
        window.minSize = NSSize(width: 800, height: 600)
        super.init(window: window)
        window.delegate = self
        configureView()
        loadEntries()
    }

    required init?(coder: NSCoder) { nil }

    func show() {
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func configureView() {
        guard let content = window?.contentView else { return }
        let buttonBar = NSStackView()
        buttonBar.orientation = .horizontal
        buttonBar.spacing = 8
        buttonBar.translatesAutoresizingMaskIntoConstraints = false

        currentButton.target = self
        currentButton.action = #selector(extractToCurrentDirectory)
        chooseButton.target = self
        chooseButton.action = #selector(chooseExtractionDirectory)
        exitButton.target = self
        exitButton.action = #selector(closeArchiveBrowser)
        buttonBar.addArrangedSubview(currentButton)
        buttonBar.addArrangedSubview(chooseButton)
        buttonBar.addArrangedSubview(NSView())
        buttonBar.addArrangedSubview(exitButton)

        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("archive-name"))
        nameColumn.title = "名称"
        nameColumn.width = 390
        let sizeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("archive-size"))
        sizeColumn.title = "大小"
        sizeColumn.width = 110
        let dateColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("archive-date"))
        dateColumn.title = "创建时间"
        dateColumn.width = 170
        outlineView.addTableColumn(nameColumn)
        outlineView.addTableColumn(sizeColumn)
        outlineView.addTableColumn(dateColumn)
        outlineView.outlineTableColumn = nameColumn
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.rowSizeStyle = .medium

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.documentView = outlineView

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = .secondaryLabelColor
        content.addSubview(buttonBar)
        content.addSubview(scroll)
        content.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            buttonBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            buttonBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            buttonBar.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: buttonBar.bottomAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            statusLabel.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    private func loadEntries() {
        currentButton.isEnabled = false
        chooseButton.isEnabled = false
        Task { [weak self] in
            guard let self else { return }
            do {
                let entries = try await service.zipEntries(in: archiveURL)
                roots = makeTree(from: entries)
                outlineView.reloadData()
                for root in roots where root.isDirectory { outlineView.expandItem(root) }
                statusLabel.stringValue = "共 \(entries.count) 个项目"
                currentButton.isEnabled = true
                chooseButton.isEnabled = true
            } catch {
                statusLabel.stringValue = "无法读取压缩包：\(error.localizedDescription)"
            }
        }
    }

    private func makeTree(from entries: [FileOperationService.ZipEntry]) -> [Node] {
        var roots: [Node] = []
        for entry in entries {
            let path = entry.path
            let components = path.split(separator: "/").map(String.init).filter { $0 != "." && !$0.isEmpty }
            guard !components.isEmpty else { continue }
            var siblings = roots
            var parent: Node?
            for (index, component) in components.enumerated() {
                let isDirectory = index < components.count - 1 || path.hasSuffix("/")
                let node: Node
                if let existing = siblings.first(where: { $0.title == component }) {
                    node = existing
                    node.isDirectory = node.isDirectory || isDirectory
                } else {
                    let isLeaf = index == components.count - 1
                    node = Node(
                        title: component,
                        isDirectory: isDirectory,
                        size: isLeaf ? entry.uncompressedSize : nil,
                        date: isLeaf ? entry.date : nil
                    )
                    if let parent { parent.children.append(node) } else { roots.append(node) }
                }
                if index == components.count - 1 {
                    node.size = entry.uncompressedSize
                    node.date = entry.date
                }
                parent = node
                siblings = node.children
            }
        }
        func sort(_ nodes: inout [Node]) {
            nodes.sort {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            for node in nodes { sort(&node.children) }
        }
        sort(&roots)
        return roots
    }

    @objc private func extractToCurrentDirectory() {
        extract(to: currentDirectory)
    }

    @objc private func chooseExtractionDirectory() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "解压到这里"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destination = panel.url else { return }
            self?.extract(to: destination)
        }
    }

    @objc private func closeArchiveBrowser() {
        close()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    private func extract(to destination: URL) {
        currentButton.isEnabled = false
        chooseButton.isEnabled = false
        statusLabel.stringValue = "正在解压到 \(destination.path)…"
        Task { [weak self] in
            guard let self else { return }
            do {
                try await service.extractZip(archiveURL, to: destination)
                statusLabel.stringValue = "解压完成：\(destination.path)"
                currentButton.isEnabled = true
                chooseButton.isEnabled = true
                onExtracted()
            } catch {
                statusLabel.stringValue = "解压失败：\(error.localizedDescription)"
                currentButton.isEnabled = true
                chooseButton.isEnabled = true
            }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Node)?.isDirectory == true
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node, let tableColumn else { return nil }
        let isNameColumn = tableColumn.identifier.rawValue == "archive-name"
        let identifier = NSUserInterfaceItemIdentifier("archive-entry-\(tableColumn.identifier.rawValue)")
        let cell = (outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView) ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let image = NSImageView()
            let label = NSTextField(labelWithString: "")
            image.translatesAutoresizingMaskIntoConstraints = false
            label.translatesAutoresizingMaskIntoConstraints = false
            if isNameColumn {
                cell.imageView = image
                cell.addSubview(image)
            }
            cell.textField = label
            cell.addSubview(label)
            var constraints = [
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ]
            if isNameColumn {
                constraints.append(contentsOf: [
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    image.widthAnchor.constraint(equalToConstant: 16),
                    image.heightAnchor.constraint(equalToConstant: 16),
                    label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6)
                ])
            } else {
                constraints.append(label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4))
            }
            NSLayoutConstraint.activate(constraints)
            return cell
        }()
        switch tableColumn.identifier.rawValue {
        case "archive-name":
            cell.textField?.stringValue = node.title
            let symbol = node.isDirectory ? "folder" : "doc"
            cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        case "archive-size":
            cell.textField?.stringValue = node.isDirectory ? "" : node.size.map {
                ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
            } ?? ""
        case "archive-date":
            cell.textField?.stringValue = node.date.map(Self.dateFormatter.string) ?? ""
        default:
            cell.textField?.stringValue = ""
        }
        return cell
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}
