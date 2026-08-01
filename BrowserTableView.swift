import AppKit

@MainActor
final class BrowserTableView: NSTableView {
    var onOpen: (() -> Void)?
    var onNavigateUp: (() -> Void)?
    var onRename: (() -> Void)?
    var contextMenuProvider: ((Int) -> NSMenu?)?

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
