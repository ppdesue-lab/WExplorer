import AppKit

enum TextFileLoader {
    enum LoadError: LocalizedError {
        case fileTooLarge
        case unsupportedEncoding

        var errorDescription: String? {
            switch self {
            case .fileTooLarge: return "文件超过 50 MB，无法安全地作为文本载入。"
            case .unsupportedEncoding: return "无法识别该文件的文本编码。"
            }
        }
    }

    static let maximumSize = 50 * 1024 * 1024

    static func load(_ url: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard (values.fileSize ?? 0) <= maximumSize else { throw LoadError.fileTooLarge }
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            for encoding in [String.Encoding.utf8, .utf16, .utf32, .isoLatin1] {
                if let text = String(data: data, encoding: encoding) { return text }
            }
            throw LoadError.unsupportedEncoding
        }.value
    }
}

@MainActor
final class TextFileViewerController: NSWindowController, NSWindowDelegate {
    private let fileURL: URL
    private let textView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "正在读取…")
    var onClose: (() -> Void)?

    init(fileURL: URL) {
        self.fileURL = fileURL
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(fileURL.lastPathComponent) — 文本查看器"
        window.minSize = NSSize(width: 800, height: 600)
        super.init(window: window)
        window.delegate = self
        configureView()
        loadText()
    }

    required init?(coder: NSCoder) { nil }

    func show() {
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func configureView() {
        guard let content = window?.contentView else { return }
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindPanel = true
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        scroll.documentView = textView

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = .secondaryLabelColor
        content.addSubview(scroll)
        content.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -6),
            statusLabel.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    private func loadText() {
        Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await TextFileLoader.load(fileURL)
                textView.string = text
                statusLabel.stringValue = "\(text.count) 个字符 · \(fileURL.path)"
            } catch {
                textView.string = ""
                statusLabel.stringValue = "无法作为文本打开：\(error.localizedDescription)"
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
