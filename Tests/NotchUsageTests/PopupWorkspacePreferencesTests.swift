import Carbon.HIToolbox
import Foundation
import NotchUsageCore

@MainActor
enum PopupWorkspacePreferencesTests {
    static func run() {
        TestCase.run("内测版首次启动不启用任何外部服务，保存外观也不触发连接") {
            let (defaults, name) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: name) }
            let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults, edition: .beta)
            var fresh = try store.load()
            TestCase.expectEqual(fresh.workspaceCardSections, [.quickCapture])
            TestCase.expectEqual(fresh.visibleConversationSources, [])
            TestCase.expectEqual(fresh.codexComposerEnabled, false)
            TestCase.expectNil(fresh.codexDefaultDirectoryPath)
            TestCase.expectNil(fresh.codexDefaultModel)
            TestCase.expectNil(fresh.workBuddyDefaultModel)
            for source in WorkspaceTranscriptSource.allCases {
                TestCase.expectEqual(source.isEnabled(in: fresh), false)
            }
            for module in WorkspaceModule.allCases {
                TestCase.expectEqual(PopupWorkspaceRefreshPolicy.allows(module, preferences: fresh), false)
                TestCase.expectEqual(PopupWorkspaceRefreshPolicy.allows(
                    module, preferences: fresh, force: true, edition: .beta
                ), false)
            }
            TestCase.expectEqual(fresh.quickAddEnabled, false)
            TestCase.expectEqual(fresh.webCollectionEnabled, false)
            for route in WorkspacePasteRoute.allCases {
                TestCase.expectEqual(fresh.pasteRouting[route], false)
            }
            TestCase.expectEqual(fresh.calendarEnabled, false)
            TestCase.expectEqual(fresh.calendarProviders, [])
            TestCase.expectEqual(fresh.localCalendarSourceIDs, [])
            TestCase.expectEqual(fresh.weComCalendarSourceIDs, [])
            TestCase.expectNil(fresh.weComCLICalendarSourceID)
            fresh.appearance = .dark
            try store.save(fresh)
            let restored = try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults, edition: .beta).load()
            TestCase.expectEqual(restored, fresh)
            TestCase.expectEqual(NexusEdition.beta.allowsAutomaticDiscovery(isEnabled: false), false)
            TestCase.expectEqual(NexusEdition.local.allowsAutomaticDiscovery(isEnabled: false), true)
        }
        TestCase.run("内测版覆盖更新保留已启用的服务和日历选择，其他服务仍关闭") {
            let (defaults, name) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: name) }
            let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults, edition: .beta)
            var selected = try store.load()
            selected.codexUsageEnabled = true
            selected.codexComposerEnabled = true
            selected.codexDefaultModel = "fixture-model"
            selected.setDSHChatEnabled(true)
            selected.calendarEnabled = true
            selected.calendarProviders = [.local]
            selected.localCalendarSourceIDs = ["fixture-calendar"]
            selected.webCollectionEnabled = true
            selected.pasteRouting.collection = true
            try store.save(selected)
            let updated = try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults, edition: .beta).load()
            TestCase.expectEqual(updated, selected)
            TestCase.expectEqual(updated.visibleConversationSources, [.codex, .dsh])
            TestCase.expectEqual(updated.activeCalendarProviders, [.local])
            TestCase.expectEqual(NexusEdition.beta.allowsAutomaticDiscovery(isEnabled: updated.codexUsageEnabled), true)
            TestCase.expectEqual(NexusEdition.beta.allowsAutomaticDiscovery(isEnabled: updated.workBuddyStatusEnabled), false)
            TestCase.expectEqual(PopupWorkspaceRefreshPolicy.allows(.workBuddyStatus, preferences: updated), false)
        }
        TestCase.run("Codex default directory persists and older settings use the dedicated directory") {
            codexDefaultDirectoryPersists()
        }
        TestCase.run("Codex 与 WorkBuddy 独立保存默认模型，旧设置跟随各自平台") {
            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            var preferences = try store.load()
            TestCase.expectNil(preferences.codexDefaultModel)
            TestCase.expectNil(preferences.workBuddyDefaultModel)
            preferences.codexDefaultModel = "fixture-fast-model"
            preferences.workBuddyDefaultModel = "fixture-workbuddy-model"
            try store.save(preferences)
            TestCase.expectEqual(try store.load().codexDefaultModel, "fixture-fast-model")
            TestCase.expectEqual(try store.load().workBuddyDefaultModel, "fixture-workbuddy-model")
            preferences.codexDefaultModel = nil
            try store.save(preferences)
            TestCase.expectNil(try store.load().codexDefaultModel)
            TestCase.expectEqual(try store.load().workBuddyDefaultModel, "fixture-workbuddy-model")
        }
        TestCase.run("workspace preferences default without changing existing connection settings") {
            defaultPreferencesDoNotChangeExistingConnectionSettings()
        }
        TestCase.run("workspace palettes persist independently and old or unknown values use classic") {
            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            let key = "popup-workspace-palette-test"
            let data = try JSONEncoder().encode(PopupWorkspacePreferences.default)
            var settings = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            settings["appearance"] = "dark"
            settings["codexUsageEnabled"] = false
            let storedPalettes: [(String?, String)] = [
                (nil, "classic"),
                ("mistBlue", "mistBlue"),
                ("softMoss", "softMoss"),
                ("mutedLavender", "mutedLavender"),
                ("future-palette", "classic"),
            ]
            for (stored, expected) in storedPalettes {
                settings["palette"] = stored
                defaults.set(try JSONSerialization.data(withJSONObject: settings), forKey: key)
                let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults, key: key)
                var preferences = try store.load()
                TestCase.expectEqual(preferences.appearance, .dark)
                TestCase.expectEqual(preferences.codexUsageEnabled, false)
                preferences.appearance = .light
                try store.save(preferences)
                let reloaded = try store.load()
                TestCase.expectEqual(reloaded.appearance, .light)
                let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(reloaded)) as? [String: Any]
                TestCase.expectEqual(saved?["palette"] as? String, expected)
            }
        }
        TestCase.run("N-020 新增配色与明暗模式独立保存和重读") {
            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            let reopenedStore = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            let newPaletteValues = ["warmApricot", "dustyRose", "graphite"]
            let newPalettes = WorkspacePalette.allCases.filter { newPaletteValues.contains($0.rawValue) }
            TestCase.expectEqual(newPalettes.map(\.rawValue), newPaletteValues)

            for palette in newPalettes {
                var preferences = try reopenedStore.load()
                let previousAppearance = preferences.appearance
                preferences.palette = palette
                try store.save(preferences)
                let afterPaletteChange = try reopenedStore.load()
                TestCase.expectEqual(afterPaletteChange.palette, palette)
                TestCase.expectEqual(afterPaletteChange.appearance, previousAppearance)

                for appearance in WorkspaceAppearance.allCases {
                    preferences.appearance = appearance
                    try store.save(preferences)
                    let afterAppearanceChange = try reopenedStore.load()
                    TestCase.expectEqual(afterAppearanceChange.palette, palette)
                    TestCase.expectEqual(afterAppearanceChange.appearance, appearance)
                }
            }
        }
        TestCase.run("workspace font sizes migrate older settings and save per application") {
            let encoded = try JSONEncoder().encode(PopupWorkspacePreferences.default)
            var settings = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] ?? [:]
            settings.removeValue(forKey: "fontSizes")
            settings["appearance"] = "dark"
            let legacyData = try JSONSerialization.data(withJSONObject: settings)
            var preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: legacyData)
            TestCase.expectEqual(preferences.fontSize(for: .tickTick), .small)
            TestCase.expectEqual(preferences.fontSize(for: .codex), .standard)
            TestCase.expectEqual(preferences.appearance, .dark)

            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            var store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            preferences.setFontSize(.large, for: .tickTick)
            preferences.setFontSize(.small, for: .workBuddy)
            try store.save(preferences)
            store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            var reloaded = try store.load()
            TestCase.expectEqual(reloaded.fontSize(for: .tickTick), .large)
            TestCase.expectEqual(reloaded.fontSize(for: .workBuddy), .small)
            TestCase.expectEqual(reloaded.fontSize(for: .codex), .standard)
            reloaded.setFontSize(.small, for: .tickTick)
            TestCase.expectEqual(reloaded.fontSize(for: .tickTick), .small)
            TestCase.expectEqual(reloaded.fontSize(for: .workBuddy), .small)

            settings["fontSizes"] = ["codex": "large", "muse": "future-size"]
            let newerData = try JSONSerialization.data(withJSONObject: settings)
            let withUnknownSize = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: newerData)
            TestCase.expectEqual(withUnknownSize.fontSize(for: .codex), .large)
            TestCase.expectEqual(withUnknownSize.fontSize(for: .muse), .standard)
        }
        TestCase.run("workspace preferences hide quick add without forgetting its choice") {
            quickAddDependencyPreservesStoredChoice()
        }
        TestCase.run("workspace preferences encode the TickTick date range and overdue choice separately") {
            let data = try JSONEncoder().encode(PopupWorkspacePreferences.default)
            var settings = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            TestCase.expectEqual(settings["tickTickTaskRange"] as? String, "today")
            TestCase.expectEqual(settings["tickTickIncludesOverdue"] as? Bool, true)
            settings.removeValue(forKey: "tickTickIncludesOverdue")
            settings["appearance"] = "dark"
            let legacySettings: [(String?, TickTickTaskRange, Bool)] = [
                (nil, .today, true),
                ("todayAndOverdue", .today, true),
                ("today", .today, false),
                ("nextThreeDays", .nextThreeDays, false),
                ("nextSevenDays", .nextSevenDays, false),
                ("nextFourteenDays", .nextFourteenDays, false),
            ]
            for (storedRange, expectedRange, expectedOverdue) in legacySettings {
                settings["tickTickTaskRange"] = storedRange
                let legacyData = try JSONSerialization.data(withJSONObject: settings)
                let migrated = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: legacyData)
                TestCase.expectEqual(migrated.tickTickTaskRange, expectedRange)
                TestCase.expectEqual(migrated.tickTickIncludesOverdue, expectedOverdue)
                TestCase.expectEqual(migrated.appearance, .dark)
            }

            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            var updated = PopupWorkspacePreferences.default
            updated.tickTickTaskRange = .nextThreeDays
            try store.save(updated)
            TestCase.expectEqual(try store.load(), updated)
            updated.tickTickIncludesOverdue = false
            updated.tickTickTaskRange = .today
            try store.save(updated)
            TestCase.expectEqual(try store.load(), updated)
        }
        TestCase.run("workspace settings default and persist Codex task composer visibility") {
            codexComposerVisibilityDefaultsAndRoundTrips()
        }
        TestCase.run("速记保存快捷键默认 Command Return，旧设置可迁移并独立保存改键") {
            var stored = try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(PopupWorkspacePreferences.default)
            ) as? [String: Any] ?? [:]
            stored.removeValue(forKey: "quickCaptureSaveShortcut")
            stored["quickCaptureShortcut"] = ["keyCode": Int(kVK_ANSI_N), "modifiers": Int(controlKey | optionKey | shiftKey)]
            let original = try JSONSerialization.data(withJSONObject: stored)
            var preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: original)
            TestCase.expectEqual(preferences.quickCaptureSaveShortcut.compactDisplayName, "⌘↩")
            TestCase.expectEqual(preferences.quickCaptureSaveShortcut.matchesKeyPress(
                keyCode: UInt32(kVK_ANSI_KeypadEnter), modifiers: UInt32(cmdKey)
            ), true)
            TestCase.expectEqual(preferences.quickCaptureSaveShortcut.matchesKeyPress(
                keyCode: UInt32(kVK_Return), modifiers: UInt32(cmdKey | shiftKey)
            ), false)
            let custom = NotionMeetingNotesShortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(cmdKey | optionKey))
            preferences.quickCaptureSaveShortcut = custom
            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            try store.save(preferences)
            let restored = try store.load()
            TestCase.expectEqual(restored.quickCaptureSaveShortcut, custom)
            let roundTrip = try JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as? [String: Any]
            TestCase.expectEqual(roundTrip?["quickCaptureShortcut"] == nil, true)
        }
        TestCase.run("合并入口后沿用旧去向和三组快捷键，分别修改并重新加载时互不覆盖") {
            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            let key = "com.lucasfong.codex-notch.popup-workspace-preferences"
            let legacy = Data("""
            {
              "codexUsageEnabled": false, "tickTickTasksEnabled": false, "quickAddEnabled": false,
              "appearance": "dark", "collectionDragEnabled": false, "notesProvider": "obsidian",
              "sectionOrder": ["quickCapture", "calendar", "tickTick", "aiChat"],
              "notionMeetingNotesShortcut": {"keyCode": \(kVK_F2), "modifiers": \(controlKey)},
              "notionNoteShortcut": {"keyCode": \(kVK_ANSI_B), "modifiers": \(controlKey | optionKey)},
              "quickCaptureSaveShortcut": {"keyCode": \(kVK_ANSI_S), "modifiers": \(cmdKey | shiftKey)}
            }
            """.utf8)
            defaults.set(legacy, forKey: key)
            defaults.set("飞书", forKey: "quickCaptureDestination")
            let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
            let initial = try store.load()
            TestCase.expectEqual(initial.notesProvider, .obsidian)
            TestCase.expectEqual(initial.notionMeetingNotesShortcut, .init(keyCode: UInt32(kVK_F2), modifiers: UInt32(controlKey)))
            TestCase.expectEqual(initial.notionNoteShortcut, .init(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | optionKey)))
            TestCase.expectEqual(initial.quickCaptureSaveShortcut, .init(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(cmdKey | shiftKey)))
            TestCase.expectEqual(initial.sectionOrder.first, .quickCapture)
            TestCase.expectEqual(initial.webCollectionEnabled, false)
            TestCase.expectEqual(QuickCaptureDestination.load(from: defaults), .feishu)

            QuickCaptureDestination.notion.save(to: defaults)
            TestCase.expectEqual(defaults.data(forKey: key), legacy)
            var captureEdit = initial
            captureEdit.quickCaptureSaveShortcut = .quickCaptureSaveDefault
            try store.save(captureEdit)
            var notesEdit = try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load()
            TestCase.expectEqual(notesEdit, captureEdit)
            TestCase.expectEqual(QuickCaptureDestination.load(from: defaults), .notion)
            notesEdit.notesProvider = .feishu
            notesEdit.notionNoteShortcut = .noteDefault
            try store.save(notesEdit)
            let reloaded = try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load()
            TestCase.expectEqual(reloaded, notesEdit)
            TestCase.expectEqual(reloaded.quickCaptureSaveShortcut, .quickCaptureSaveDefault)
            TestCase.expectEqual(reloaded.notionMeetingNotesShortcut, initial.notionMeetingNotesShortcut)
            TestCase.expectEqual(defaults.string(forKey: "quickCaptureDestination"), "Notion")

            QuickCaptureDestination.obsidian.save(to: defaults)
            TestCase.expectEqual(defaults.string(forKey: "quickCaptureDestination"), "Obsidian")
            TestCase.expectEqual(try store.load(), reloaded)
            try store.save(initial)
            TestCase.expectEqual(QuickCaptureDestination.load(from: defaults), .obsidian)
            TestCase.expectEqual(try store.load(), initial)
        }
        TestCase.run("速记去向缺失或无效时沿用 Flomo 默认值，读取不写回") {
            let (defaults, suiteName) = makeDefaults()
            defer { removeDefaults(defaults, suiteName: suiteName) }
            TestCase.expectEqual(QuickCaptureDestination.load(from: defaults), .flomo)
            TestCase.expectNil(defaults.object(forKey: "quickCaptureDestination"))
            defaults.set("unknown", forKey: "quickCaptureDestination")
            TestCase.expectEqual(QuickCaptureDestination.load(from: defaults), .flomo)
            TestCase.expectEqual(defaults.string(forKey: "quickCaptureDestination"), "unknown")
        }
        TestCase.run("下线旧对话入口后保留其他平台排序、字号和可见性") {
            let data = Data("""
            {
              "codexUsageEnabled": true, "tickTickTasksEnabled": false, "quickAddEnabled": false,
              "appearance": "dark", "chatModelComposerEnabled": true, "dshChatEnabled": true,
              "conversationOrder": ["chatModel", "dsh", "workBuddy", "codex", "navi", "muse"],
              "fontSizes": {"chatModel": "large", "dsh": "small"}
            }
            """.utf8)
            let settings = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(settings.visibleConversationSources, [.dsh, .workBuddy, .codex])
            TestCase.expectEqual(settings.conversationOrder, [.dsh, .workBuddy, .codex, .navi, .muse, .antigravity])
            TestCase.expectEqual(settings.fontSizes, ["dsh": .small])
            let saved = try JSONEncoder().encode(settings)
            TestCase.expectEqual(String(decoding: saved, as: UTF8.self).contains("chatModel"), false)
            TestCase.expectEqual(try JSONDecoder().decode(PopupWorkspacePreferences.self, from: saved), settings)
        }
        TestCase.run("workspace refresh policy skips disabled modules") {
            refreshPolicySkipsDisabledModules()
        }
        TestCase.run("existing workspace settings show WorkBuddy status by default") {
            existingSettingsDefaultWorkBuddyStatusToEnabled()
        }
        TestCase.run("workspace preferences round trip through local app settings") {
            preferencesRoundTripThroughLocalAppSettings()
        }
        TestCase.run("workspace appearance resolves the system setting before applying it") {
            appearanceResolvesSystemSetting()
        }
        TestCase.run("workspace settings preserve raw quick-add choice across a fresh local store") {
            settingsRoundTripPreservesRawQuickAddChoice()
        }
        TestCase.run("workspace identifies the first visible module for its settings entry") {
            primaryVisibleModuleFollowsVisibleModuleOrder()
        }
        TestCase.run("workspace settings retain a disabled menu-bar entry") {
            menuBarEntryVisibilityRoundTripsThroughLocalAppSettings()
        }
        TestCase.run("existing workspace settings enable the menu-bar entry by default") {
            existingSettingsDefaultMenuBarEntryToEnabled()
        }
        TestCase.run("workspace settings default and persist drag collection") {
            collectionDragDefaultsAndRoundTrips()
        }
        TestCase.run("workspace settings persist the editable meeting-notes shortcut") {
            meetingNotesShortcutDefaultsAndRoundTrips()
        }
        TestCase.run("workspace settings persist a separate editable Notion note shortcut") {
            notionNoteShortcutDefaultsAndRoundTrips()
        }
    }

    private static func codexDefaultDirectoryPersists() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let original = try? store.load()
        TestCase.expectEqual(original?.codexDefaultDirectoryURL, FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Codex/Nexus", isDirectory: true))
        var changed = original ?? .default
        changed.codexDefaultDirectoryPath = "/tmp/my-codex-project"
        try? store.save(changed)
        let restored = try? UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load()
        TestCase.expectEqual(restored?.codexDefaultDirectoryURL.path, "/tmp/my-codex-project")
    }

    private static func defaultPreferencesDoNotChangeExistingConnectionSettings() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        defaults.set("existing-token", forKey: "dida-token")
        defaults.set("work", forKey: "dida-project")

        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)

        TestCase.expectEqual(try? store.load(), .default)
        TestCase.expectEqual(defaults.string(forKey: "dida-token"), "existing-token")
        TestCase.expectEqual(defaults.string(forKey: "dida-project"), "work")
    }

    private static func quickAddDependencyPreservesStoredChoice() {
        let preferences = PopupWorkspacePreferences(
            tickTickTasksEnabled: false,
            quickAddEnabled: true
        )

        TestCase.expectEqual(preferences.quickAddEnabled, true)
        TestCase.expectEqual(preferences.normalized.quickAddEnabled, false)
        TestCase.expectEqual(preferences.showsQuickAdd, false)
    }

    private static func codexComposerVisibilityDefaultsAndRoundTrips() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let legacyPreferences = """
        {
          "notchEnabled": true,
          "codexUsageEnabled": true,
          "tickTickTasksEnabled": false,
          "quickAddEnabled": false,
          "appearance": "system"
        }
        """.data(using: .utf8)!
        defaults.set(legacyPreferences, forKey: "com.lucasfong.codex-notch.popup-workspace-preferences")

        TestCase.expectEqual(try? store.load().codexComposerEnabled, true)

        let hiddenComposer = PopupWorkspacePreferences(codexComposerEnabled: false)
        try? store.save(hiddenComposer)

        TestCase.expectEqual(try? UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load().codexComposerEnabled, false)
    }

    private static func refreshPolicySkipsDisabledModules() {
        let preferences = PopupWorkspacePreferences(
            codexUsageEnabled: true,
            tickTickTasksEnabled: false
        )

        TestCase.expectEqual(PopupWorkspaceRefreshPolicy.allows(.codexUsage, preferences: preferences), true)
        TestCase.expectEqual(PopupWorkspaceRefreshPolicy.allows(.tickTickTasks, preferences: preferences), false)
        TestCase.expectEqual(PopupWorkspaceRefreshPolicy.allows(.workBuddyStatus, preferences: preferences), true)
    }

    private static func preferencesRoundTripThroughLocalAppSettings() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        defaults.set("existing-token", forKey: "dida-token")
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let expected = PopupWorkspacePreferences(
            notchEnabled: false,
            codexUsageEnabled: false,
            tickTickTasksEnabled: true,
            quickAddEnabled: false,
            appearance: .dark
        )

        try? store.save(expected)

        TestCase.expectEqual(try? store.load(), expected)
        TestCase.expectEqual(defaults.string(forKey: "dida-token"), "existing-token")
    }

    private static func appearanceResolvesSystemSetting() {
        TestCase.expectEqual(WorkspaceAppearance.system.resolved(systemIsDark: true), .dark)
        TestCase.expectEqual(WorkspaceAppearance.system.resolved(systemIsDark: false), .light)
        TestCase.expectEqual(WorkspaceAppearance.dark.resolved(systemIsDark: false), .dark)
        TestCase.expectEqual(WorkspaceAppearance.light.resolved(systemIsDark: true), .light)
    }

    private static func settingsRoundTripPreservesRawQuickAddChoice() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        defaults.set("existing-token", forKey: "dida-token")
        let expected = PopupWorkspacePreferences(
            notchEnabled: false,
            codexUsageEnabled: false,
            tickTickTasksEnabled: false,
            quickAddEnabled: true,
            appearance: .dark
        )

        let firstStore = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        try? firstStore.save(expected)
        let freshStore = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)

        let restored = try? freshStore.load()
        TestCase.expectEqual(restored, expected)
        TestCase.expectEqual(restored?.quickAddEnabled, true)
        TestCase.expectEqual(restored?.normalized.showsQuickAdd, false)
        TestCase.expectEqual(defaults.string(forKey: "dida-token"), "existing-token")
    }

    private static func primaryVisibleModuleFollowsVisibleModuleOrder() {
        TestCase.expectEqual(PopupWorkspacePreferences().primaryVisibleModule, .codexUsage)
        TestCase.expectEqual(
            PopupWorkspacePreferences(codexUsageEnabled: false, workBuddyStatusEnabled: false).primaryVisibleModule,
            .tickTickTasks
        )
        TestCase.expectEqual(
            PopupWorkspacePreferences(codexUsageEnabled: false, workBuddyStatusEnabled: true, tickTickTasksEnabled: false).primaryVisibleModule,
            .workBuddyStatus
        )
        TestCase.expectEqual(
            PopupWorkspacePreferences(codexUsageEnabled: false, workBuddyStatusEnabled: false, tickTickTasksEnabled: false).primaryVisibleModule,
            nil
        )
    }

    private static func meetingNotesShortcutDefaultsAndRoundTrips() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let custom = NotionMeetingNotesShortcut(
            keyCode: UInt32(kVK_ANSI_K),
            modifiers: UInt32(controlKey | optionKey)
        )
        var preferences = PopupWorkspacePreferences()
        preferences.notionMeetingNotesShortcut = custom

        try? store.save(preferences)
        let restored = try? store.load()

        TestCase.expectEqual(PopupWorkspacePreferences().notionMeetingNotesShortcut, .default)
        TestCase.expectEqual(restored?.notionMeetingNotesShortcut, custom)
    }

    private static func notionNoteShortcutDefaultsAndRoundTrips() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let custom = NotionMeetingNotesShortcut(
            keyCode: UInt32(kVK_ANSI_B),
            modifiers: UInt32(controlKey | optionKey)
        )
        var preferences = PopupWorkspacePreferences()
        preferences.notionNoteShortcut = custom

        try? store.save(preferences)
        let restored = try? store.load()

        TestCase.expectEqual(PopupWorkspacePreferences().notionNoteShortcut, .noteDefault)
        TestCase.expectEqual(restored?.notionNoteShortcut, custom)
        TestCase.expectEqual(
            PopupWorkspacePreferences().notionMeetingNotesShortcut == PopupWorkspacePreferences().notionNoteShortcut,
            false
        )
    }

    private static func menuBarEntryVisibilityRoundTripsThroughLocalAppSettings() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let rawPreferences = """
        {
          "notchEnabled": true,
          "codexUsageEnabled": true,
          "tickTickTasksEnabled": true,
          "quickAddEnabled": true,
          "menuBarIconEnabled": false,
          "appearance": "system"
        }
        """.data(using: .utf8)!
        defaults.set(rawPreferences, forKey: "com.lucasfong.codex-notch.popup-workspace-preferences")

        let restored = try? store.load()
        let encoded = try? JSONEncoder().encode(restored)
        let object = encoded.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }

        TestCase.expectEqual(object?["menuBarIconEnabled"] as? Bool, false)
    }

    private static func existingSettingsDefaultMenuBarEntryToEnabled() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let legacyPreferences = """
        {
          "notchEnabled": false,
          "codexUsageEnabled": true,
          "tickTickTasksEnabled": false,
          "quickAddEnabled": false,
          "appearance": "dark"
        }
        """.data(using: .utf8)!
        defaults.set(legacyPreferences, forKey: "com.lucasfong.codex-notch.popup-workspace-preferences")

        let restored = try? store.load()
        let encoded = try? JSONEncoder().encode(restored)
        let object = encoded.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }

        TestCase.expectEqual(object?["menuBarIconEnabled"] as? Bool, true)
        TestCase.expectEqual(object?["notchEnabled"] as? Bool, false)
        TestCase.expectEqual(object?["appearance"] as? String, "dark")
    }

    private static func existingSettingsDefaultWorkBuddyStatusToEnabled() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let legacyPreferences = """
        {
          "notchEnabled": true,
          "codexUsageEnabled": true,
          "tickTickTasksEnabled": false,
          "quickAddEnabled": false,
          "appearance": "dark"
        }
        """.data(using: .utf8)!
        defaults.set(legacyPreferences, forKey: "com.lucasfong.codex-notch.popup-workspace-preferences")

        let restored = try? store.load()

        TestCase.expectEqual(restored?.workBuddyStatusEnabled, true)
        TestCase.expectEqual(restored?.codexDefaultDirectoryURL, PopupWorkspacePreferences.default.codexDefaultDirectoryURL)
        TestCase.expectEqual(PopupWorkspaceRefreshPolicy.allows(.workBuddyStatus, preferences: restored ?? .default), true)
    }

    private static func collectionDragDefaultsAndRoundTrips() {
        let (defaults, suiteName) = makeDefaults()
        defer { removeDefaults(defaults, suiteName: suiteName) }
        let store = UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults)
        let legacyPreferences = """
        {
          "notchEnabled": true,
          "codexUsageEnabled": true,
          "tickTickTasksEnabled": true,
          "quickAddEnabled": true,
          "appearance": "system"
        }
        """.data(using: .utf8)!
        defaults.set(legacyPreferences, forKey: "com.lucasfong.codex-notch.popup-workspace-preferences")

        let legacyRestored = try? store.load()
        TestCase.expectEqual(legacyRestored?.webCollectionEnabled, true)
        let legacyEncoded = legacyRestored.flatMap { try? JSONEncoder().encode($0) }
        let legacyObject = legacyEncoded.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        TestCase.expectEqual(legacyObject?["collectionDragEnabled"] as? Bool, true)

        let disabledPreferences = """
        {
          "notchEnabled": true,
          "codexUsageEnabled": true,
          "tickTickTasksEnabled": true,
          "quickAddEnabled": true,
          "collectionDragEnabled": false,
          "appearance": "system"
        }
        """.data(using: .utf8)!
        defaults.set(disabledPreferences, forKey: "com.lucasfong.codex-notch.popup-workspace-preferences")

        let disabledRestored = try? UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load()
        TestCase.expectEqual(disabledRestored?.webCollectionEnabled, false)
        let disabledEncoded = disabledRestored.flatMap { try? JSONEncoder().encode($0) }
        let disabledObject = disabledEncoded.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        TestCase.expectEqual(disabledObject?["collectionDragEnabled"] as? Bool, false)
    }

    private static func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "CodexNotchTests.PopupWorkspace.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suiteName)!, suiteName)
    }

    private static func removeDefaults(_ defaults: UserDefaults, suiteName: String) {
        defaults.removePersistentDomain(forName: suiteName)
    }
}
