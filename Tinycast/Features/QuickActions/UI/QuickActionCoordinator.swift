import AppKit
import Observation

@MainActor
@Observable
final class QuickActionCoordinator {
    private let settings: AppSettings
    private let store: QuickActionSettingsStore
    private let customActions: CustomQuickActionStore
    private let injector: TextInjector
    private let appIndex: AppIndex
    private let hotKeys: HotKeyManager
    private let favorites: FavoritesStore
    private let visibility: VisibilityStore
    private let ranking: LauncherRankingStore
    private let aliases: AliasStore
    private let paletteCoordinator: PaletteCoordinator
    private let panels = QuickActionPanelController()
    private unowned let core: AppCore

    private static let launcherCommands = Set(BuiltInQuickAction.allCases.map(CommandID.init))

    /// One at a time: two runs race for one selection, and the second overwrites the first's work.
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    /// Cancellation is cooperative, so a cancelled run must not hide the pill a newer run showed.
    @ObservationIgnored private var progressOwner: Int?

    init(
        settings: AppSettings, store: QuickActionSettingsStore,
        customActions: CustomQuickActionStore, injector: TextInjector,
        appIndex: AppIndex, hotKeys: HotKeyManager, favorites: FavoritesStore,
        visibility: VisibilityStore, ranking: LauncherRankingStore, aliases: AliasStore,
        paletteCoordinator: PaletteCoordinator, core: AppCore
    ) {
        self.settings = settings
        self.store = store
        self.customActions = customActions
        self.injector = injector
        self.appIndex = appIndex
        self.hotKeys = hotKeys
        self.favorites = favorites
        self.visibility = visibility
        self.ranking = ranking
        self.aliases = aliases
        self.paletteCoordinator = paletteCoordinator
        self.core = core
    }

    func applyEnabled() {
        appIndex.setCommandsVisible(Self.launcherCommands, settings.quickActionsEnabled)
        applyCustomQuickActionsPresence()
        guard settings.quickActionsEnabled else {
            cancel()
            return
        }
        store.resolveModel(
            appleIntelligenceEnabled: core.aiSettings.isRouteEnabled(.appleIntelligence),
            appleIntelligenceAvailable: core.aiSettings.isAppleIntelligenceAvailable())
        loadLanguages()
    }

    /// Enabling is consent: reading a selection and typing over it both need Accessibility.
    func setEnabled(_ enabled: Bool) {
        guard enabled != settings.quickActionsEnabled else { return }
        guard enabled else {
            settings.quickActionsEnabled = false
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        Task {
            guard
                await core.confirm(
                    title: String(localized: "Enable Quick Actions?"),
                    message: String(
                        localized: """
                            Tinycast needs the Accessibility permission to read the text you have \
                            selected in other apps and replace it. Nothing is read until you press \
                            a shortcut.
                            """),
                    symbol: "wand.and.sparkles", confirmTitle: String(localized: "Continue"),
                    tone: .neutral,
                    confirmRole: .standard)
            else { return }
            settings.quickActionsEnabled = true
            // The one prompt for this feature, raised from the gesture that asked for it.
            Permissions.ensureAccessibility()
        }
    }

    func applyCustomQuickActionsPresence() {
        appIndex.setCustomQuickActions(
            settings.quickActionsEnabled ? customActions.actions : [])
    }

    // MARK: - The reader's own actions

    /// The route is stored only once the record is on disk, so a refused save leaves neither behind.
    func addCustomQuickAction(
        _ draft: CustomQuickAction, model: AIModelSelection?
    ) throws(CustomQuickActionError) {
        let action = try customActions.add(draft)
        store.setModelOverride(model, for: .custom(action))
    }

    func updateCustomQuickAction(
        _ draft: CustomQuickAction, model: AIModelSelection?
    ) throws(CustomQuickActionError) {
        try customActions.update(draft)
        store.setModelOverride(model, for: .custom(draft))
    }

    func setPreviewsResult(_ previews: Bool, id: UUID) {
        do {
            try customActions.setPreviewsResult(previews, id: id)
        } catch {
            report(error)
        }
    }

    func deleteCustomQuickAction(id: UUID) async {
        guard let action = customActions.action(id: id) else { return }
        guard
            await core.confirm(
                title: String(localized: "Delete “\(action.name)”?"),
                message: String(localized: "Its instructions, shortcut and learned ranking go with it."),
                symbol: action.symbol, confirmTitle: String(localized: "Delete"))
        else { return }
        // Unwound only once the row is gone, so a kept record never loses its shortcut.
        do {
            guard let removed = try customActions.remove(id: id) else { return }
            removeCustomQuickActionReferences(removed)
        } catch {
            report(error)
        }
    }

    private func report(_ error: CustomQuickActionError) {
        Task {
            await core.showNotice(
                title: String(localized: "Couldn’t Save the Change"), message: error.localizedDescription,
                symbol: CustomQuickAction.sfSymbol, tone: .danger)
        }
    }

    private func removeCustomQuickActionReferences(_ action: CustomQuickAction) {
        let hotKeyAction = HotKeyAction.quickAction(id: action.id)
        if hotKeys.recordingAction == hotKeyAction { hotKeys.recordingAction = nil }
        hotKeys.setBinding(nil, for: hotKeyAction)
        store.setModelOverride(nil, for: .custom(action))
        favorites.remove(keys: [action.entryID])
        visibility.removeItemKeys([action.entryID])
        aliases.removeKeys([action.entryID])
        ranking.reset(itemKey: action.entryID)
    }

    private enum Destination {
        case externalApp(NSRunningApplication?)
        case editable(QuickActionEditableSelection)
    }

    func run(id: UUID, fromLauncher: Bool = false) {
        guard let action = customActions.action(id: id) else { return }
        run(.custom(action), fromLauncher: fromLauncher)
    }

    func run(_ action: QuickAction, fromLauncher: Bool = false) {
        guard settings.quickActionsEnabled, running == nil else { return }
        let target: Destination
        if !fromLauncher, let window = NSApp.keyWindow {
            // An unavailable local selection must never fall through to the previous external app.
            guard !(window is QuickActionPanel),
                let selection = QuickActionEditableSelection(window: window)
            else {
                reportRefusal(.noSelection)
                return
            }
            target = .editable(selection)
        } else {
            target = .externalApp(paletteCoordinator.targetApp)
            if paletteCoordinator.isVisible {
                paletteCoordinator.hidePalette(restoreFocus: false)
            }
        }
        start { [weak self] in await self?.begin(action, target: target) }
    }

    func keepsSourcePaletteOnResign(_ window: NSWindow) -> Bool {
        panels.isTakingKey(from: window)
    }

    func cancel() {
        generation += 1
        running?.cancel()
        running = nil
        hideProgress(ownedBy: progressOwner)
        panels.dismiss()
    }

    /// The generation stops a superseded task from clearing the newer handle as it finishes.
    private func start(_ work: @escaping @MainActor () async -> Void) {
        generation += 1
        let mine = generation
        running?.cancel()
        running = Task { [weak self] in
            await work()
            guard let self, mine == self.generation else { return }
            self.running = nil
        }
    }

    private func begin(_ action: QuickAction, target: Destination) async {
        let selection: String
        do {
            switch target {
            case .externalApp(let app):
                selection = try await QuickActionRunner.selection(in: app, using: injector)
            case .editable(let source):
                selection = try QuickActionRunner.accepted(source.text)
            }
        } catch let failure as QuickActionFailure {
            reportRefusal(failure)
            return
        } catch {
            core.showMessage(error.localizedDescription, tone: .danger)
            return
        }
        let state = QuickActionPanelState(
            action: action, original: selection, targetLanguage: targetLanguage)
        let previews = store.settings.previewsResult(action)
        if previews { present(state, target: target) }
        await perform(state, target: target, previewing: previews)
    }

    /// A missing permission cannot be fixed from a pill that fades, so it earns a dialog instead.
    private func reportRefusal(_ failure: QuickActionFailure) {
        guard failure.opensAccessibilitySettings else {
            core.showMessage(failure.localizedDescription, tone: .danger)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        Task {
            guard
                await core.reportFailure(
                    title: String(localized: "Quick Actions can't read your selection"),
                    message: String(
                        localized: """
                            Tinycast needs the Accessibility permission to read the text you have \
                            selected and replace it. If Tinycast is already listed, switch it off \
                            and on again — a rebuilt app keeps a stale entry.
                            """),
                    symbol: "wand.and.sparkles", recovery: String(localized: "Open System Settings"))
            else { return }
            Permissions.openAccessibilitySettings()
        }
    }

    private func perform(
        _ state: QuickActionPanelState, target: Destination, previewing: Bool
    ) async {
        do {
            let text = try await produce(state, previewing: previewing)
            guard !Task.isCancelled else { return }
            state.finish(text)
            if previewing { return }
            deliver(text, to: target, action: state.action)
        } catch let error where error is CancellationError || Task.isCancelled {
            return
        } catch TextTranslator.Failure.notInstalled(let language) {
            // A HUD cannot say where the download lives, so this has to become a panel.
            if !previewing { present(state, target: target) }
            state.requireLanguageDownload(language)
        } catch {
            report(error, state: state, previewing: previewing)
        }
    }

    /// Without a panel there is nothing on screen saying the model is working, so the pill says it.
    private func produce(
        _ state: QuickActionPanelState, previewing: Bool
    ) async throws -> String {
        guard !previewing else { return try await generate(state, streaming: true) }
        let mine = generation
        progressOwner = mine
        core.showProgress(state.action.progressTitle, onCancel: { [weak self] in self?.cancel() })
        defer { hideProgress(ownedBy: mine) }
        return try await generate(state, streaming: false)
    }

    private func hideProgress(ownedBy owner: Int?) {
        guard let owner, progressOwner == owner else { return }
        progressOwner = nil
        core.hideProgress()
    }

    private func generate(
        _ state: QuickActionPanelState, streaming: Bool
    ) async throws -> String {
        if state.action.usesTranslationFramework {
            return try await TextTranslator.translate(state.original, to: state.targetLanguage)
        }
        let provider = try core.quickActionProvider(for: state.action)
        return try await QuickActionRunner.run(
            state.action, selection: state.original, using: provider,
            instructionOverride: store.settings.instructionOverride(for: state.action),
            onDelta: { delta in
                guard streaming else { return }
                state.append(delta)
            })
    }

    /// A replacement that never lands would otherwise lose the reply, so the clipboard keeps it.
    private func deliver(_ text: String, to target: Destination, action: QuickAction) {
        let onDelivered: @MainActor @Sendable () -> Void = { [weak self] in
            self?.core.showMessage(String(localized: "\(action.title) applied"))
        }
        let onFailed: @MainActor @Sendable () -> Void = { [weak self] in
            Paster.copyPlainText(text)
            self?.core.showMessage(
                String(localized: "\(action.title) couldn't replace the selection — copied instead"),
                tone: .danger)
        }
        switch target {
        case .externalApp(let app):
            injector.replaceSelection(
                with: text, in: app, onDelivered: onDelivered, onFailed: onFailed)
        case .editable(let source):
            if source.replace(with: text) { onDelivered() } else { onFailed() }
        }
    }

    /// A failure the reader cannot see is a hotkey that silently did nothing.
    private func report(_ error: Error, state: QuickActionPanelState, previewing: Bool) {
        guard previewing else {
            core.showMessage(error.localizedDescription, tone: .danger)
            return
        }
        state.fail(error.localizedDescription)
    }

    private func present(_ state: QuickActionPanelState, target: Destination) {
        let sourceWindow: NSWindow?
        if case .editable(let source) = target { sourceWindow = source.window } else { sourceWindow = nil }
        panels.present(
            state,
            metrics: settings.interfaceSize.metrics,
            languages: offeredLanguages,
            sourceWindow: sourceWindow,
            onSourceFocusLost: { [weak self] window in
                guard window is PalettePanel else { return }
                self?.paletteCoordinator.hidePalette(restoreFocus: false)
            },
            onRetranslate: { [weak self] language in
                state.targetLanguage = language
                self?.rerun(state, target: target)
            },
            onReplace: { [weak self] text in
                self?.deliver(text, to: target, action: state.action)
            })
    }

    private func rerun(_ state: QuickActionPanelState, target: Destination) {
        state.restart()
        start { [weak self] in await self?.perform(state, target: target, previewing: true) }
    }

    private var targetLanguage: Locale.Language {
        let stored = store.settings.targetLanguage
        guard !stored.isEmpty else { return Locale.current.language }
        return Locale.Language(identifier: stored)
    }

    /// Observed, not ignored: it arrives after the pane has painted, and the picker has to notice.
    private(set) var offeredLanguages: [Locale.Language] = []
    @ObservationIgnored private var languageLoad: Task<Void, Never>?

    func loadLanguages() {
        guard offeredLanguages.isEmpty, languageLoad == nil else { return }
        languageLoad = Task { [weak self] in
            let languages = await TextTranslator.supportedLanguages()
            self?.offeredLanguages = languages
        }
    }
}
