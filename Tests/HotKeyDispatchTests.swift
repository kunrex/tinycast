import AppKit
import Carbon.HIToolbox

@main
@MainActor
struct HotKeyDispatchTests {
    static var failures = 0
    static var checks = 0

    static func check(_ name: String, _ value: Bool) {
        checks += 1
        if !value { failures += 1; print("FAIL \(name)") }
    }

    static func main() throws {
        try retiredNotesBindings()
        for includesShift in [false, true] {
            dispatch(includesShift: includesShift)
            navigationAllowanceDuringDictation(includesShift: includesShift)
        }
        navigationSuppression()
        allowance()
        print("\(checks) dispatch checks; \(failures) failures")
        if failures > 0 { exit(1) }
    }

    static func navigationSuppression() {
        let domain = "tinycast.navigation-hotkeys-test.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let manager = HotKeyManager(defaults: defaults)
        var navigationAllowed = true
        manager.allowsAction = { _ in navigationAllowed }
        manager.start(customCommandIDs: [], quicklinkIDs: [], quickActionIDs: [])
        let center = HotKeyCenter.current!
        let forward = HotKeyAction.command(.switchWindows)
        let backward = HotKeyAction.command(.switchWindowsBackwards)
        let menu = HotKeyAction.command(.searchMenuItems)
        let hyper = HotKeyBinding.combo(KeyShortcut(
            carbonKeyCode: kVK_ANSI_G,
            carbonModifiers: KeyShortcut.carbonModifiers(from: KeyShortcut.hyperChord(includesShift: true))))
        let modifier = HotKeyBinding.doubleTap(.command)
        manager.setBinding(hyper, for: forward)
        manager.setBinding(modifier, for: backward)
        manager.setBinding(.combo(KeyShortcut(carbonKeyCode: kVK_ANSI_M, carbonModifiers: cmdKey)), for: menu)
        var commands: [CommandID] = []
        manager.onRunCommand = { commands.append($0) }
        let oldCallback = center.entries[forward.defaultsKey]!
        manager.setSecureInputEquivalents(includesShift: true)
        let equivalent = "secureInputEquivalent." + forward.defaultsKey
        check("equivalent exists before mimic", center.entries[equivalent] != nil)
        let oldEquivalent = center.entries[equivalent]!
        manager.navigationMimicsMacOS = true
        check("Carbon window binding unregistered", center.entries[forward.defaultsKey] == nil)
        check("Secure Input equivalent suppressed", center.entries[equivalent] == nil)
        check("modifier route removed", !manager.modifierTapMonitor.bound.contains(modifier))
        manager.perform(forward)
        manager.perform(backward)
        oldCallback.onKeyDown(0)
        oldEquivalent.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2000)
        oldEquivalent.onKeyUp?()
        check("dispatch guard catches stale callbacks", commands.isEmpty)
        for allowed in [false, true, false, true] {
            navigationAllowed = allowed
            manager.applyAllowance()
            manager.setBinding(hyper, for: forward)
            manager.setSecureInputEquivalents(includesShift: nil)
            manager.setSecureInputEquivalents(includesShift: true)
            check(
                "allowance refresh and rebinding cannot undo Mimic suppression",
                center.entries[forward.defaultsKey] == nil && center.entries[equivalent] == nil
                    && !manager.modifierTapMonitor.bound.contains(modifier))
            oldCallback.onKeyDown(0)
            manager.modifierTapMonitor.onTrigger?(modifier)
        }
        check("overlapping allowance changes keep stale routes inert", commands.isEmpty)
        manager.perform(menu)
        check("Menu Search unaffected", commands == [.searchMenuItems] && center.entries[menu.defaultsKey] != nil)
        let persisted = defaults.string(forKey: forward.defaultsKey).flatMap {
            try? JSONDecoder().decode(HotKeyBinding.self, from: Data($0.utf8))
        }
        check("binding stays persisted", persisted == hyper && manager.binding(for: forward) == hyper)
        check("suppressed binding reserves conflicts", manager.conflictOwner(of: hyper, excluding: menu) != nil)
        manager.setSecureInputEquivalents(includesShift: nil)
        check("clearing equivalents cannot restore suppressed action", center.entries[forward.defaultsKey] == nil)
        manager.navigationMimicsMacOS = false
        check("Carbon binding restored", center.entries[forward.defaultsKey] != nil)
        check("modifier binding restored", manager.modifierTapMonitor.bound.contains(modifier))
        manager.setSecureInputEquivalents(includesShift: true)
        check("equivalent restored", center.entries[equivalent] != nil)
        manager.perform(forward)
        manager.perform(backward)
        check(
            "execution restored regardless of visibility",
            commands == [.searchMenuItems, .switchWindows, .switchWindowsBackwards])
    }

    static func navigationAllowanceDuringDictation(includesShift: Bool) {
        let domain = "tinycast.navigation-dictation-test.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let manager = HotKeyManager(defaults: defaults)
        let windows: Set<HotKeyAction> = [.command(.switchWindows), .command(.switchWindowsBackwards)]
        var navigationAllowed = true
        manager.allowsAction = { !windows.contains($0) || navigationAllowed }
        manager.start(customCommandIDs: [], quicklinkIDs: [], quickActionIDs: [])
        let center = HotKeyCenter.current!
        let modifiers = KeyShortcut.carbonModifiers(from: KeyShortcut.hyperChord(includesShift: includesShift))
        for (action, key) in [(HotKeyAction.dictation, kVK_ANSI_D),
                              (.command(.switchWindows), kVK_ANSI_G),
                              (.command(.switchWindowsBackwards), kVK_ANSI_B)] {
            manager.setBinding(.combo(KeyShortcut(carbonKeyCode: key, carbonModifiers: modifiers)), for: action)
        }
        manager.dictationEnabled = true
        manager.dictationHoldToTalk = true
        manager.setSecureInputEquivalents(includesShift: includesShift)
        navigationAllowed = false
        manager.applyAllowance()
        manager.navigationMimicsMacOS = true
        navigationAllowed = true
        manager.applyAllowance()
        check("Navigation enabled in Mimic leaves window routes unregistered", windows.allSatisfy {
            center.entries[$0.defaultsKey] == nil
                && center.entries["secureInputEquivalent." + $0.defaultsKey] == nil
        })

        var presses = 0
        var releases = 0
        var cancellations = 0
        manager.onDictationPressed = { presses += 1 }
        manager.onDictationReleased = { releases += 1 }
        manager.onDictationCancelled = { cancellations += 1 }
        let secure = center.entries["secureInputEquivalent." + HotKeyAction.dictation.defaultsKey]!
        secure.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2000)
        let registrations = center.registrationCount
        for _ in 0..<3 { manager.applyAllowance() }
        check("unchanged allowance in Mimic does not rebuild equivalents", center.registrationCount == registrations)
        check("allowance refresh preserves Secure Input dictation hold",
              presses == 1 && releases == 0 && cancellations == 0)
        secure.onKeyUp?()
        check("preserved Secure Input hold releases normally", releases == 1 && cancellations == 0)
        manager.navigationMimicsMacOS = false
        check("leaving Mimic restores allowed window routes", windows.allSatisfy {
            center.entries[$0.defaultsKey] != nil
                && center.entries["secureInputEquivalent." + $0.defaultsKey] != nil
        })
    }

    static func retiredNotesBindings() throws {
        let domain = "tinycast.retired-hotkeys-test.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let binding = HotKeyBinding.combo(
            KeyShortcut(carbonKeyCode: kVK_ANSI_G, carbonModifiers: controlKey))
        let json = String(decoding: try JSONEncoder().encode(binding), as: UTF8.self)
        let keys = ["show-notes", "create-note", "search-notes"].map { "hotkey.command:" + $0 }
        for key in keys { defaults.set(json, forKey: key) }
        let manager = HotKeyManager(defaults: defaults)
        manager.start(customCommandIDs: [], quicklinkIDs: [], quickActionIDs: [])
        check("retired Notes bindings do not register", HotKeyCenter.current?.entries.isEmpty == true)
        check("retired Notes preferences remain untouched", keys.allSatisfy {
            defaults.string(forKey: $0) == json
        })
        manager.setBinding(binding, for: .togglePalette)
        check("retired Notes chord is available to another action",
            manager.binding(for: .togglePalette) == binding)
    }

    static func dispatch(includesShift: Bool) {
        let domain = "tinycast.hotkey-dispatch-test.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let manager = HotKeyManager(defaults: defaults)
        let center = HotKeyCenter.current!
        var presses = 0
        var releases = 0
        var cancellations = 0
        var palette = 0
        manager.onDictationPressed = { presses += 1 }
        manager.onDictationReleased = { releases += 1 }
        manager.onDictationCancelled = { cancellations += 1 }
        manager.onTogglePalette = { palette += 1 }
        manager.dictationEnabled = true
        manager.dictationHoldToTalk = true
        let chord = KeyShortcut.hyperChord(includesShift: includesShift)
        let hyper = KeyShortcut(
            carbonKeyCode: kVK_ANSI_G, carbonModifiers: KeyShortcut.carbonModifiers(from: chord))
        let control = KeyShortcut(carbonKeyCode: kVK_ANSI_G, carbonModifiers: controlKey)
        manager.setBinding(.combo(hyper), for: .dictation)
        let normal = center.entries[HotKeyAction.dictation.defaultsKey]!
        normal.onKeyDown(0)
        normal.onKeyUp?()
        check("normal dictation has both callbacks", presses == 1 && releases == 1)
        manager.setSecureInputEquivalents(includesShift: includesShift)
        let id = "secureInputEquivalent." + HotKeyAction.dictation.defaultsKey
        let secure = center.entries[id]!
        secure.onKeyDown(CGEventFlags.maskControl.rawValue | 1)
        secure.onKeyUp?()
        check("Left Control cannot invoke Hyper", presses == 1 && releases == 1)
        secure.onKeyDown(CGEventFlags.maskControl.rawValue)
        secure.onKeyUp?()
        check("missing side identity cannot invoke Hyper", presses == 1)
        secure.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2000)
        secure.onKeyUp?()
        check("Right Control dispatches Hyper and release", presses == 2 && releases == 2)
        secure.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2001)
        secure.onKeyUp?()
        check("both Controls keep the reserved Right Control route", presses == 3 && releases == 3)
        manager.setBinding(.combo(control), for: .togglePalette)
        check(
            "shared Control combination has one registration",
            center.entries.values.filter { $0.shortcut == control }.count == 1)
        let shared = center.entries[id]!
        shared.onKeyDown(CGEventFlags.maskControl.rawValue | 1)
        shared.onKeyUp?()
        check(
            "Left Control retains its ordinary Tinycast binding",
            palette == 1 && presses == 3 && releases == 3)
        shared.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2000)
        shared.onKeyUp?()
        check(
            "Right Control selects Hyper rather than ordinary binding",
            palette == 1 && presses == 4 && releases == 4)
        shared.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2000)
        manager.recordingAction = .togglePalette
        manager.recordingAction = nil
        let resumed = center.entries[id]!
        let beforeResume = presses
        resumed.onKeyDown(CGEventFlags.maskControl.rawValue | 1)
        resumed.onKeyUp?()
        check("recording clears the previous Hyper press route", presses == beforeResume && palette == 2)
        let beforeCancellation = cancellations
        resumed.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2000)
        manager.setSecureInputEquivalents(includesShift: nil)
        check("leaving Secure Input cancels an active hold", cancellations == beforeCancellation + 1)
        check("leaving Secure Input removes equivalent", center.entries[id] == nil)
        check(
            "leaving Secure Input restores ordinary registration",
            center.entries[HotKeyAction.togglePalette.defaultsKey]?.shortcut == control)
        manager.setSecureInputEquivalents(includesShift: includesShift)
        manager.setBinding(nil, for: .dictation)
        check("unbinding removes equivalent", center.entries[id] == nil)
        check(
            "unbinding preserves ordinary Control registration",
            center.entries[HotKeyAction.togglePalette.defaultsKey]?.shortcut == control)
        manager.setBinding(.combo(hyper), for: .dictation)
        manager.setBinding(nil, for: .togglePalette)
        check(
            "deleting ordinary binding preserves Hyper equivalent",
            center.entries[id]?.shortcut == control
                && center.entries[HotKeyAction.togglePalette.defaultsKey] == nil)
        manager.setSecureInputEquivalents(includesShift: nil)
        manager.setBinding(.combo(control), for: .dictation)
        manager.setBinding(.combo(hyper), for: .togglePalette)
        manager.setSecureInputEquivalents(includesShift: includesShift)
        let swappedID = "secureInputEquivalent." + HotKeyAction.togglePalette.defaultsKey
        let swapped = center.entries[swappedID]!
        let beforePress = presses
        let beforeRelease = releases
        swapped.onKeyDown(CGEventFlags.maskControl.rawValue | 1)
        swapped.onKeyUp?()
        check(
            "ordinary Control dictation still releases through a shared registration",
            presses == beforePress + 1 && releases == beforeRelease + 1)
        swapped.onKeyDown(CGEventFlags.maskControl.rawValue | 0x2000)
        swapped.onKeyUp?()
        check(
            "Hyper selects the other action in a shared registration",
            palette == 3 && presses == beforePress + 1)
    }

    static func allowance() {
        let domain = "tinycast.hotkey-allowance-test.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let manager = HotKeyManager(defaults: defaults)
        let center = HotKeyCenter.current!
        var refused: Set<HotKeyAction> = []
        manager.allowsAction = { !refused.contains($0) }
        let actions: [HotKeyAction] = [
            .command(.sample), .customCommand(id: UUID()), .systemAction(id: .sample),
            .app(bundleID: "sample"), .settingsPane(bundleID: "sample"), .togglePalette,
            .quicklink(id: UUID()), .quickAction(id: UUID()), .appleShortcut(id: UUID()),
            .snippet(id: "sample"), .extensionCommand(entryID: "sample"), .dictation
        ]
        for (offset, action) in actions.enumerated() {
            let shortcut = KeyShortcut(carbonKeyCode: kVK_F1 + offset, carbonModifiers: cmdKey)
            manager.setBinding(.combo(shortcut), for: action)
        }
        func registered(_ action: HotKeyAction) -> Bool { center.entries[action.defaultsKey] != nil }
        check("allowed actions register", actions.allSatisfy(registered))
        refused = Set(actions)
        manager.applyAllowance()
        check("refused actions unregister", !actions.contains(where: registered))
        let late = HotKeyAction.quicklink(id: UUID())
        refused.insert(late)
        manager.setBinding(.combo(KeyShortcut(carbonKeyCode: kVK_ANSI_Q, carbonModifiers: cmdKey)), for: late)
        check("binding a refused action leaves it unregistered", !registered(late))
        refused = []
        manager.applyAllowance()
        check("re-allowed actions register again", (actions + [late]).allSatisfy(registered))

        let chord = KeyShortcut.hyperChord(includesShift: false)
        let hyper = KeyShortcut(
            carbonKeyCode: kVK_ANSI_H, carbonModifiers: KeyShortcut.carbonModifiers(from: chord))
        let command = HotKeyAction.command(.sample)
        let equivalentID = "secureInputEquivalent." + command.defaultsKey
        manager.setBinding(.combo(hyper), for: command)
        refused = [command]
        manager.applyAllowance()
        manager.setSecureInputEquivalents(includesShift: false)
        check("refused action gets no Secure Input equivalent", center.entries[equivalentID] == nil)
        refused = []
        manager.applyAllowance()
        check("re-allowed action gets its Secure Input equivalent", center.entries[equivalentID] != nil)

        let snippet = HotKeyAction.snippet(id: "sample")
        let relaunched = HotKeyManager(defaults: defaults)
        let relaunchedCenter = HotKeyCenter.current!
        var snippetsLoaded = false
        relaunched.allowsAction = { $0 != snippet || snippetsLoaded }
        relaunched.start(
            customCommandIDs: [], quicklinkIDs: [], quickActionIDs: [])
        check("snippet waits at launch", relaunchedCenter.entries[snippet.defaultsKey] == nil)
        snippetsLoaded = true
        relaunched.applyAllowance()
        check("snippet registers once loaded", relaunchedCenter.entries[snippet.defaultsKey] != nil)
    }
}
