import AppKit

@MainActor
final class BrowserTableView: NSTableView {
    var onOpen: (() -> Void)?
    var onNavigateUp: (() -> Void)?
    var onRename: (() -> Void)?
    var onCopy: (() -> Void)?
    var onCut: (() -> Void)?
    var onPaste: (() -> Void)?
    var onDropURLs: (([URL]) -> Bool)?
    var contextMenuProvider: ((Int) -> NSMenu?)?
    private var controlDragSelection: IndexSet?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !draggedURLs(from: sender).isEmpty else { return [] }
        return .copy
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !draggedURLs(from: sender).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = draggedURLs(from: sender)
        return !urls.isEmpty && (onDropURLs?(urls) ?? false)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        if event.modifierFlags.contains(.control), row >= 0 {
            var selection = selectedRowIndexes
            if selection.contains(row) {
                selection.remove(row)
            } else {
                selection.insert(row)
            }
            selectRowIndexes(selection, byExtendingSelection: false)
            controlDragSelection = selection
        }
        super.mouseDown(with: event)
        controlDragSelection = nil
    }

    override func mouseDragged(with event: NSEvent) {
        if let controlDragSelection {
            selectRowIndexes(controlDragSelection, byExtendingSelection: false)
        }
        super.mouseDragged(with: event)
    }

    private func draggedURLs(from sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL]) ?? []
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        if clickedRow >= 0 {
            if !selectedRowIndexes.contains(clickedRow) {
                selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
            }
        } else {
            deselectAll(nil)
        }
        return contextMenuProvider?(clickedRow)
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": onCopy?(); return
            case "x": onCut?(); return
            case "v": onPaste?(); return
            default: break
            }
        }
        let hasCommandModifiers = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if !hasCommandModifiers && (event.keyCode == 36 || event.keyCode == 76) {
            onOpen?()
            return
        }
        if !hasCommandModifiers && event.keyCode == 51 {
            onNavigateUp?()
            return
        }
        if !hasCommandModifiers && event.keyCode == 120 {
            onRename?()
            return
        }
        super.keyDown(with: event)
    }
}
