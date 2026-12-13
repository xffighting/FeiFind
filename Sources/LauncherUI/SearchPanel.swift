import AppKit
import Carbon.HIToolbox

final class SearchPanel: NSPanel {
    var handle: ((Shortcut) -> Void)?
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: LauncherView.boundsRect, styleMask: [.borderless], backing: .buffered, defer: false)
        title = "飞寻"
        isFloatingPanel = true
        level = .floating
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        animationBehavior = .none
    }

    func position() {
        let cursor = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        setFrameOrigin(NSPoint(x: round(area.midX - frame.width / 2),
                               y: round(area.minY + max(0, area.height - frame.height) * 0.62)))
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown, attachedSheet == nil else { return super.sendEvent(event) }
        let editor = firstResponder as? NSTextView
        let marked = editor?.hasMarkedText() == true
        let selected = (editor?.selectedRange().length ?? 0) > 0
        if let shortcut = Shortcut.match(event.keyCode, event.modifierFlags, composing: marked, hasSelection: selected) {
            handle?(shortcut)
            return
        }
        // A menu-bar-only app may not have a main Edit menu to route these.
        let flags = event.modifierFlags.intersection([.control, .command, .option, .shift])
        if let editor, !marked, flags == .command {
            switch Int(event.keyCode) {
            case kVK_ANSI_A: editor.selectAll(nil); return
            case kVK_ANSI_C: editor.copy(nil); return
            case kVK_ANSI_X: editor.cut(nil); return
            case kVK_ANSI_V: editor.pasteAsPlainText(nil); return
            case kVK_ANSI_Z: editor.undoManager?.undo(); return
            default: break
            }
        }
        super.sendEvent(event)
    }
}

final class ResultsTable: NSTableView {
    var contextMenu: ((Int) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenu?(row(at: convert(event.locationInWindow, from: nil)))
    }
}
