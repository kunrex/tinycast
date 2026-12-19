import AppKit

@main
@MainActor
struct QuickActionEditableSelectionTests {
    static var failures = 0

    static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            failures += 1
            print("FAIL: \(message)")
        }
    }

    static func main() {
        _ = NSApplication.shared
        testTextView()
        testFieldEditor()
        testPreviewFocus()
        if failures > 0 { exit(1) }
        print("Quick Action editable selection passed")
    }

    static func testTextView() {
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        editor.allowsUndo = true
        editor.string = "Avant 👋 après"
        let window = makeWindow(content: editor)
        defer { window.close() }
        window.makeFirstResponder(editor)
        let range = (editor.string as NSString).range(of: "👋")
        editor.setSelectedRange(range)
        let selection = QuickActionEditableSelection(window: window)
        expect(selection?.text == "👋", "capture uses the native Unicode selection")
        expect(selection?.replace(with: "bonjour") == true, "replacement succeeds")
        expect(editor.string == "Avant bonjour après", "only the captured range changes")
        expect(selection?.replace(with: "again") == false, "a destination is not reusable")
        editor.undoManager?.undo()
        expect(editor.string == "Avant 👋 après", "native undo restores the source")
        editor.setSelectedRange(range)
        let staleRange = QuickActionEditableSelection(window: window)
        editor.setSelectedRange(NSRange(location: 0, length: 1))
        expect(staleRange?.replace(with: "wrong") == false, "range changes refuse delivery")
        editor.setSelectedRange(range)
        let staleContent = QuickActionEditableSelection(window: window)
        editor.string = "Other 👋 après"
        editor.setSelectedRange(range)
        expect(staleContent?.replace(with: "wrong") == false, "content changes refuse delivery")
        editor.isEditable = false
        expect(QuickActionEditableSelection(window: window) == nil, "read-only text is refused")
        editor.isEditable = true
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        expect(QuickActionEditableSelection(window: window) == nil, "empty selection is refused")
        editor.setMarkedText("composing", selectedRange: NSRange(location: 0, length: 2),
                             replacementRange: NSRange(location: 0, length: 0))
        expect(QuickActionEditableSelection(window: window) == nil, "marked text is refused")
        editor.unmarkText()
        editor.setSelectedRange(NSRange(location: 0, length: 2))
        let closed = QuickActionEditableSelection(window: window)
        window.orderOut(nil)
        expect(closed?.replace(with: "wrong") == false, "a hidden source refuses delivery")
    }

    static func testFieldEditor() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        let field = NSTextField(string: "selected")
        let other = NSTextField(string: "selected")
        let secure = NSSecureTextField(string: "secret")
        for (index, view) in [field, other, secure].enumerated() {
            view.frame = NSRect(x: 0, y: index * 30, width: 200, height: 25)
            content.addSubview(view)
        }
        let window = makeWindow(content: content)
        defer { window.close() }
        window.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.selectAll(nil)
        let selection = QuickActionEditableSelection(window: window)
        expect(selection?.text == "selected", "shared field editor captures its owner")
        expect(selection?.replace(with: "replacement") == true, "field replacement succeeds")
        expect(field.stringValue == "replacement", "didChangeText updates the owning field")
        (field.currentEditor() as? NSTextView)?.selectAll(nil)
        let stale = QuickActionEditableSelection(window: window)
        window.makeFirstResponder(other)
        (other.currentEditor() as? NSTextView)?.selectAll(nil)
        expect(stale?.replace(with: "wrong") == false, "shared editor reuse refuses delivery")
        window.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.selectAll(nil)
        expect(stale?.replace(with: "wrong") == false, "returning to an ended session stays invalid")
        window.makeFirstResponder(secure)
        (secure.currentEditor() as? NSTextView)?.selectAll(nil)
        expect(QuickActionEditableSelection(window: window) == nil, "secure fields are refused")
    }

    static func testPreviewFocus() {
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        editor.string = "source"
        let source = makeWindow(content: editor)
        source.makeKey()
        source.makeFirstResponder(editor)
        editor.selectAll(nil)
        let selection = QuickActionEditableSelection(window: source)
        let preview = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                              styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        preview.isReleasedWhenClosed = false
        defer { preview.close(); source.close() }
        preview.makeKeyAndOrderFront(nil)
        expect(source.firstResponder === editor, "preview focus retains the source responder")
        preview.orderOut(nil)
        expect(selection?.replace(with: "result") == true, "preview key handoff preserves delivery")
        editor.selectAll(nil)
        let composing = QuickActionEditableSelection(window: source)
        editor.setMarkedText("composing", selectedRange: NSRange(location: 0, length: 2),
                             replacementRange: NSRange(location: 0, length: 0))
        expect(composing?.replace(with: "wrong") == false, "composition started during generation refuses delivery")
        editor.unmarkText()
    }

    static func makeWindow(content: NSView) -> NSWindow {
        let window = NSWindow(contentRect: content.frame, styleMask: .titled,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.orderFront(nil)
        return window
    }

    final class Editor: NSTextView {
        private let editingUndo = UndoManager()
        override var undoManager: UndoManager? { editingUndo }
    }
}
