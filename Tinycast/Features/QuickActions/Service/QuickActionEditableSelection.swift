import AppKit
import Carbon.HIToolbox

/// A native edit destination, never a licence to inject events into Tinycast.
@MainActor
final class QuickActionEditableSelection: NSObject {
    private weak var editor: NSTextView?
    private weak var field: NSTextField?
    private weak var delegate: AnyObject?
    private weak var storage: NSTextStorage?
    private(set) weak var window: NSWindow?
    private var editingEnded = false
    private let usesFieldEditor: Bool
    private let original: String
    private let range: NSRange
    let text: String

    init?(window: NSWindow) {
        guard window.isVisible, let editor = window.firstResponder as? NSTextView,
            editor.window === window, editor.isEditable,
            !editor.hasMarkedText(), !IsSecureEventInputEnabled(),
            editor.selectedRanges.count == 1, let storage = editor.textStorage
        else { return nil }
        let field = editor.isFieldEditor ? editor.delegate as? NSTextField : nil
        if editor.isFieldEditor {
            guard let field, !(field is NSSecureTextField), !(field.cell is NSSecureTextFieldCell),
                field.isEnabled, field.isEditable,
                field.currentEditor() === editor, field.window === window
            else { return nil }
        }
        let range = editor.selectedRange()
        guard range.length > 0, let selected = Range(range, in: editor.string) else { return nil }
        self.editor = editor
        self.field = field
        self.delegate = editor.delegate
        self.storage = storage
        self.window = window
        usesFieldEditor = editor.isFieldEditor
        original = editor.string
        self.range = range
        text = String(editor.string[selected])
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(didEndEditing), name: NSText.didEndEditingNotification,
            object: editor)
        if let field {
            NotificationCenter.default.addObserver(
                self, selector: #selector(didEndEditing), name: NSControl.textDidEndEditingNotification,
                object: field)
        }
    }

    @objc private func didEndEditing(_ notification: Notification) {
        editingEnded = true
    }

    func replace(with text: String) -> Bool {
        guard !editingEnded, let editor, let window, let storage, window.isVisible,
            editor.window === window, window.firstResponder === editor,
            editor.isEditable, !editor.hasMarkedText(), !IsSecureEventInputEnabled(),
            editor.isFieldEditor == usesFieldEditor,
            editor.delegate === delegate, editor.textStorage === storage,
            editor.string == original, editor.selectedRanges.count == 1,
            editor.selectedRange() == range
        else { return false }
        if usesFieldEditor {
            guard let field, !(field is NSSecureTextField), !(field.cell is NSSecureTextFieldCell),
                field.isEnabled, field.isEditable,
                field.window === window, field.currentEditor() === editor
            else { return false }
        }
        editor.breakUndoCoalescing()
        guard editor.shouldChangeText(in: range, replacementString: text) else { return false }
        storage.replaceCharacters(in: range, with: text)
        editor.didChangeText()
        editor.setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
        editor.breakUndoCoalescing()
        return true
    }
}
