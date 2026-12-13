import Foundation

@main
enum SettingsBackupDecodingTests {
    static func main() throws {
        let binding = HotKeyBinding.globe
        let shortcut = try JSONSerialization.jsonObject(with: JSONEncoder().encode(binding))
        let legacyCalendarSettings: [String: Any] = [
            "calendarEnabled": true, "calendarShowInLauncher": true, "calendarLauncherLimit": 5,
            "calendarSpan": 2, "joinWindowMinutes": 5, "autoJoinMeetings": true,
            "autoJoinConfirms": false, "autoJoinNamedProvidersOnly": true, "cameraPreview": true,
            "meetingBrowser": "com.example.browser", "menuBarEvents": 2,
            "calendarMenuBarDisplay": 1, "menuBarLinkedEventsOnly": true,
            "calendarMenuBarHidesWhenEmpty": false, "hideCurrentEvent": 5
        ]
        let settings: [String: Any] = [
            "appearance": "dark", "clipboardEnabled": false, "clipboardRetentionDays": 90,
            "navigationEnabled": true, "menuSearchDisabledApps": ["com.example.private"],
            "menuSearchShowsAppleMenu": false, "language": "ja", "notesEnabled": true,
            "notesRendersMarkdown": true, "notesShowsFormattingBar": false, "notesShowsInMenuBar": true,
            "windowManagementEnabled": true, "windowManagementGap": 8,
            "windowManagementCycleMode": "cycle", "windowRoomsShowInLauncher": false
        ].merging(legacyCalendarSettings) { current, _ in current }
        let object: [String: Any] = [
            "settings": settings,
            "hotkeys": [
                "togglePalette": shortcut,
                "commands": ["command:switch-windows": shortcut, "command:create-room": shortcut],
                "apps": ["com.example.app": shortcut],
                "windowCommands": ["left-half": shortcut], "windowLayouts": ["old-layout": shortcut],
                "windowRooms": ["old-room": shortcut], "customWindowSizes": ["old-size": shortcut]
            ],
            "favoriteApps": ["com.example.app", "command:switch-windows"],
            "hiddenLauncherItems": ["command:search-menu-items"],
            "hiddenLauncherKinds": ["systemAction"], "launcherAliases": ["com.example.app": "work"],
            "pinnedEmoji": ["😀"],
            "customWindowSizes": [["id": "retired"]], "windowLayouts": [["id": "retired"]],
            "windowRooms": [["id": "retired"]]
        ]
        let backup = try SettingsBackup(json: JSONSerialization.data(withJSONObject: object))
        precondition(backup.settings?.appearance == "dark")
        precondition(backup.settings?.clipboardEnabled == false)
        precondition(backup.settings?.clipboardRetentionDays == 90)
        precondition(backup.settings?.navigationEnabled == true)
        precondition(backup.settings?.navigationMimicsMacOS == nil)
        precondition(backup.settings?.fileSearchIncludesHiddenFiles == nil)
        precondition(backup.settings?.spotlightTintEnabled == nil)
        precondition(backup.settings?.spotlightTintColor == nil)
        precondition(backup.settings?.menuSearchDisabledApps == ["com.example.private"])
        precondition(backup.settings?.menuSearchShowsAppleMenu == false)
        precondition(backup.settings?.language == "ja")
        precondition(backup.hotkeys?.togglePalette == binding)
        precondition(backup.hotkeys?.commands?["command:switch-windows"] == binding)
        precondition(backup.hotkeys?.apps?["com.example.app"] == binding)
        precondition(backup.favoriteApps == ["com.example.app", "command:switch-windows"])
        precondition(backup.hiddenLauncherItems == ["command:search-menu-items"])
        precondition(backup.hiddenLauncherKinds == ["systemAction"])
        precondition(backup.launcherAliases == ["com.example.app": "work"])
        precondition(backup.pinnedEmoji == ["😀"])
        let encoded = try JSONSerialization.jsonObject(with: backup.encoded()) as! [String: Any]
        let encodedSettings = encoded["settings"] as! [String: Any]
        let encodedHotkeys = encoded["hotkeys"] as! [String: Any]
        precondition(encodedSettings["fileSearchIncludesHiddenFiles"] == nil)
        for key in ["customWindowSizes", "windowLayouts", "windowRooms"] {
            precondition(encoded[key] == nil)
            precondition(encodedHotkeys[key] == nil)
        }
        precondition(encodedHotkeys["windowCommands"] == nil)
        for key in settings.keys where key.hasPrefix("window") || key.hasPrefix("notes") {
            precondition(encodedSettings[key] == nil)
        }
        for key in legacyCalendarSettings.keys {
            precondition(encodedSettings[key] == nil)
        }
        let unknownLegacyValues = Dictionary(
            uniqueKeysWithValues: legacyCalendarSettings.keys.map {
                ($0, ["unknown": []] as [String: [Int]])
            })
        let legacyOnly = try SettingsBackup(json: JSONSerialization.data(
            withJSONObject: ["settings": unknownLegacyValues]))
        let legacyEncoded = try JSONSerialization.jsonObject(with: legacyOnly.encoded()) as! [String: Any]
        precondition((legacyEncoded["settings"] as! [String: Any]).isEmpty)
        let decodedAgain = try SettingsBackup(json: backup.encoded())
        precondition(decodedAgain.hotkeys?.commands?["command:switch-windows"] == binding)
        precondition(decodedAgain.settings?.clipboardRetentionDays == 90)
        precondition(decodedAgain.settings?.fileSearchIncludesHiddenFiles == nil)
        for enabled in [true, false] {
            let hiddenFiles = try SettingsBackup(json: JSONSerialization.data(
                withJSONObject: ["settings": ["fileSearchIncludesHiddenFiles": enabled]]))
            precondition(hiddenFiles.settings?.fileSearchIncludesHiddenFiles == enabled)
            let hiddenFilesEncoded = try JSONSerialization.jsonObject(
                with: hiddenFiles.encoded()) as! [String: Any]
            let hiddenFilesSettings = hiddenFilesEncoded["settings"] as! [String: Any]
            precondition(hiddenFilesSettings["fileSearchIncludesHiddenFiles"] as? Bool == enabled)
            let hiddenFilesRestored = try SettingsBackup(json: hiddenFiles.encoded())
            precondition(hiddenFilesRestored.settings?.fileSearchIncludesHiddenFiles == enabled)
            var updated = backup
            updated.settings?.spotlightTintEnabled = enabled
            updated.settings?.spotlightTintColor = "#12345680"
            updated.settings?.navigationMimicsMacOS = enabled
            let restored = try SettingsBackup(json: updated.encoded())
            precondition(restored.settings?.navigationMimicsMacOS == enabled)
            precondition(restored.settings?.spotlightTintEnabled == enabled)
            precondition(restored.settings?.spotlightTintColor == "#12345680")
            precondition(restored.hotkeys?.commands?["command:switch-windows"] == binding)
        }
        print("SettingsBackupDecodingTests passed")
    }
}
