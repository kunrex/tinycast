import AppKit
import SwiftUI

/// Owns the result panel: one at a time, and the target app keeps its selection while it is up.
@MainActor
final class QuickActionPanelController: NSObject, NSWindowDelegate {
    private var panel: QuickActionPanel?
    private var state: QuickActionPanelState?
    private var onReplace: ((String) -> Void)?
    private var onRetranslate: ((Locale.Language) -> Void)?
    private weak var sourceWindow: NSWindow?
    private var onSourceFocusLost: ((NSWindow) -> Void)?
    private var takingKey = false

    func isTakingKey(from window: NSWindow) -> Bool {
        takingKey && sourceWindow === window
    }

    /// Clear of the pointer, so the panel never opens under the hand that summoned it.
    private static let cursorOffset: CGFloat = 12
    private static let screenMargin: CGFloat = 8
    private static let languageSettingsPane = "com.apple.Localization-Settings.extension"

    func present(
        _ state: QuickActionPanelState,
        metrics: InterfaceMetrics,
        languages: [Locale.Language],
        sourceWindow: NSWindow? = nil,
        onSourceFocusLost: ((NSWindow) -> Void)? = nil,
        onRetranslate: @escaping (Locale.Language) -> Void,
        onReplace: @escaping (String) -> Void
    ) {
        dismiss()
        self.state = state
        self.onReplace = onReplace
        self.onRetranslate = onRetranslate
        self.sourceWindow = sourceWindow
        self.onSourceFocusLost = onSourceFocusLost

        let hosting = NSHostingView(
            rootView: QuickActionResultView(
                state: state,
                languages: languages,
                onReplace: { [weak self] in self?.replace(state.output) },
                onCopy: { [weak self] in self?.copyOutput() },
                onCancel: { [weak self] in self?.dismiss(restoreSource: true) },
                onRetranslate: { [weak self] in self?.onRetranslate?($0) },
                onOpenLanguageSettings: { [weak self] in self?.openLanguageSettings() },
                onHeight: { [weak self] in self?.resize(toHeight: $0) }
            ).environment(\.metrics, metrics).motionScope())
        // The controller owns the frame; without this the top edge drifts as the reply grows.
        hosting.sizingOptions = []
        // Its tallest, so the first frame is never short; the view reports the real height at once.
        hosting.setFrameSize(
            NSSize(width: metrics.size.quickActionPanel, height: metrics.size.quickActionPanelBody))

        let panel = QuickActionPanel(content: hosting)
        panel.delegate = self
        panel.onKey = { [weak self] key in
            guard let self, let state = self.state else { return }
            switch key {
            case .replace: if state.canReplace { self.replace(state.output) }
            case .copy: if state.canReplace { self.copyOutput() }
            case .cancel: self.dismiss(restoreSource: true)
            }
        }
        self.panel = panel
        if let sourceWindow {
            panel.level = NSWindow.Level(rawValue: max(panel.level.rawValue, sourceWindow.level.rawValue + 1))
        }
        placeAtCursor(panel)
        // Non-activating like the palette: key focus without pulling the reader out of their app.
        takingKey = true
        defer { takingKey = false }
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    func dismiss(restoreSource: Bool = false) {
        guard let closing = panel else { return }
        let source = sourceWindow
        panel = nil
        state = nil
        onReplace = nil
        onRetranslate = nil
        sourceWindow = nil
        onSourceFocusLost = nil
        closing.delegate = nil
        closing.onKey = nil
        closing.orderOut(nil)
        if restoreSource, let source, source.isVisible {
            source.makeKeyAndOrderFront(nil)
        }
    }

    private func copyOutput() {
        guard let state else { return }
        Paster.copyPlainText(state.output)
    }

    private func openLanguageSettings() {
        dismiss()
        AppLauncher.openSettingsPane(bundleID: Self.languageSettingsPane)
    }

    private func replace(_ text: String) {
        let callback = onReplace
        dismiss(restoreSource: true)
        callback?(text)
    }

    /// Grows from the current top-left, so a reply landing after a drag cannot snap the panel back.
    private func resize(toHeight height: CGFloat) {
        guard let panel, height > 0, abs(height - panel.frame.height) > 0.5 else { return }
        let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        let width = panel.frame.width
        panel.setFrame(
            NSRect(x: topLeft.x, y: topLeft.y - height, width: width, height: height),
            display: true)
        clampOnScreen(panel)
    }

    private func placeAtCursor(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let size = panel.frame.size
        panel.setFrameOrigin(
            NSPoint(
                x: mouse.x + Self.cursorOffset,
                y: mouse.y - Self.cursorOffset - size.height))
        clampOnScreen(panel)
    }

    private func clampOnScreen(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = panel.frame
        let x = min(
            max(frame.minX, visible.minX + Self.screenMargin),
            max(visible.maxX - frame.width - Self.screenMargin, visible.minX + Self.screenMargin))
        let y = min(
            max(frame.minY, visible.minY + Self.screenMargin),
            max(visible.maxY - frame.height - Self.screenMargin, visible.minY + Self.screenMargin))
        guard x != frame.minX || y != frame.minY else { return }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        let source = sourceWindow
        let callback = onSourceFocusLost
        dismiss()
        // Resign arrives before the destination becomes key, just as it does for Quick Look.
        DispatchQueue.main.async { [weak source] in
            guard let source, !source.isKeyWindow else { return }
            callback?(source)
        }
    }
}
