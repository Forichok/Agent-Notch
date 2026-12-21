import AppKit
import NotchCore

/// A panel that stays non-activating (the frontmost app keeps focus) but can take keystrokes
/// while a question or plan row needs typing. A plain NSPanel with a borderless style never becomes key.
final class KeyPanel: NSPanel {
    /// Set by NotchController from the open requests; false for the wing, which has nothing to type into.
    var wantsKey = false
    override var canBecomeKey: Bool { wantsKey }
    override var canBecomeMain: Bool { false }

    /// Accessory apps have no Edit menu. Forward its shortcuts to this panel's text editor only.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard wantsKey, let editor = firstResponder as? NSTextView, editor.isEditable else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == [.command, .shift], event.keyCode == 6 { editor.undoManager?.redo(); return true }
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch event.keyCode {
        case 0: editor.selectAll(nil)
        case 6: editor.undoManager?.undo()
        case 7: editor.cut(nil)
        case 8: editor.copy(nil)
        case 9: editor.pasteAsPlainText(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

extension PendingAsk {
    /// The request has a text field: the question's own answer or the plan's comment.
    var needsTyping: Bool { event.isQuestion || event.isPlan }
}
