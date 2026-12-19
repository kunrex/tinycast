import AppKit
import SwiftUI

struct InterfaceMetrics {
    var size = Size()
    struct Size {
        var quickActionPanel: CGFloat = 400
        var quickActionPanelBody: CGFloat = 200
    }
}

private struct MetricsKey: EnvironmentKey {
    static let defaultValue = InterfaceMetrics()
}

extension EnvironmentValues {
    var metrics: InterfaceMetrics {
        get { self[MetricsKey.self] }
        set { self[MetricsKey.self] = newValue }
    }
}

extension View {
    func motionScope() -> some View { self }
}

@MainActor
final class QuickActionPanelState {
    var output = "replacement"
    var canReplace = true
}

struct QuickActionResultView: View {
    let state: QuickActionPanelState
    let languages: [Locale.Language]
    let onReplace: () -> Void
    let onCopy: () -> Void
    let onCancel: () -> Void
    let onRetranslate: (Locale.Language) -> Void
    let onOpenLanguageSettings: () -> Void
    let onHeight: (CGFloat) -> Void
    var body: some View { Color.clear }
}

@MainActor
final class QuickActionPanel: NSPanel {
    enum Key { case replace, copy, cancel }
    static weak var latest: QuickActionPanel?
    var onKey: ((Key) -> Void)?
    init(content: NSView) {
        super.init(contentRect: content.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        contentView = content
        Self.latest = self
    }
    override var canBecomeKey: Bool { true }
}

enum Paster {
    static func copyPlainText(_ text: String) {}
}

enum AppLauncher {
    static func openSettingsPane(bundleID: String) {}
}

@MainActor
private final class SourceWindow: NSWindow {
    var holdsKey = false
    var restores = 0
    override var isKeyWindow: Bool { holdsKey }
    override func makeKeyAndOrderFront(_ sender: Any?) { restores += 1 }
}

@main
@MainActor
struct QuickActionPanelTests {
    static func main() {
        _ = NSApplication.shared
        let source = SourceWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 300, height: 200),
            styleMask: .borderless, backing: .buffered, defer: false)
        let editor = NSTextView(frame: source.contentView!.bounds)
        editor.string = "original"
        source.contentView = editor
        source.orderFront(nil)
        source.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 0, length: 8))
        let selection = QuickActionEditableSelection(window: source)
        defer { source.orderOut(nil) }
        let controller = QuickActionPanelController()
        var losses = 0
        var replacements = 0
        var failures = 0
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures += 1; print("FAIL: \(message)") }
        }
        func present() -> QuickActionPanel {
            controller.present(
                QuickActionPanelState(), metrics: InterfaceMetrics(), languages: [],
                sourceWindow: source,
                onSourceFocusLost: { window in
                    check(window === source, "focus loss identifies the source owner")
                    losses += 1
                    source.orderOut(nil)
                },
                onRetranslate: { _ in },
                onReplace: { _ in
                    check(source.isVisible, "replacement runs before source teardown")
                    check(source.restores > 0, "replacement restores source focus")
                    check(selection?.replace(with: "replacement") == true,
                          "preview dismissal leaves the native selection valid for replacement")
                    replacements += 1
                })
            return QuickActionPanel.latest!
        }
        func resign(_ panel: QuickActionPanel) {
            controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        }

        let escaped = present()
        escaped.onKey?(.cancel)
        check(source.isVisible && source.restores == 1 && losses == 0,
              "Escape preserves and restores the source without reporting focus loss")
        resign(escaped)
        check(losses == 0, "late resign after Escape is ignored")

        let replaced = present()
        replaced.onKey?(.replace)
        check(replacements == 1 && source.restores == 2 && losses == 0,
              "Replace preserves and restores the source")
        resign(replaced)
        check(losses == 0, "late resign after Replace is ignored")

        let returned = present()
        resign(returned)
        source.holdsKey = true
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        check(source.isVisible && losses == 0, "clicking the source dismisses only the preview")

        source.holdsKey = false
        let outside = present()
        resign(outside)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        check(losses == 1 && !source.isVisible, "outside focus loss dismisses the source owner too")
        resign(outside)
        check(losses == 1, "focus loss is reported only once")

        print("Quick Action panel tests: \(failures) failure(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
