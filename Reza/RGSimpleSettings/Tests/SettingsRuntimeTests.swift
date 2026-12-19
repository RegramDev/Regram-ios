import Foundation
import RGAppGroupIdentifier

extension UserDefaults {
    public static let rgTestStandard = UserDefaults(suiteName: ProcessInfo.processInfo.environment["RG_TEST_SUITE"]! + "-standard")!
}

@main enum SettingsRuntimeTests {
    static func expect(_ value: @autoclosure () -> Bool, _ message: String) { if !value() { fatalError(message) } }
    static func main() throws {
        // Installed preferences must migrate before the singleton caches its wrappers.
        UserDefaults.rgTestStandard.set("3", forKey: "chatListLines")
        UserDefaults.rgTestStandard.set("hidden", forKey: "customAppBadge")
        let settings = RGSimpleSettings.shared
        expect(!settings.screenshotBadgeEnabled && settings.customAppBadge == RGAppBadgeNames.defaultName, "An installed hidden badge migrates to the disabled switch")
        expect(UserDefaults.rgTestStandard.string(forKey: "customAppBadge") == RGAppBadgeNames.defaultName, "The retired badge value is removed from storage")
        expect(!settings.hideMessageForwardButton && !settings.autoSelectDeleteModerationActions, "New chat action settings are opt-in")
        final class MessageChanges: @unchecked Sendable { var count = 0 }
        let messageChanges = MessageChanges()
        let messageObserver = NotificationCenter.default.addObserver(forName: RGSimpleSettings.featureMessagePresentationDidChange, object: nil, queue: nil) { _ in messageChanges.count += 1 }
        settings.hideMessageForwardButton = true
        settings.autoSelectDeleteModerationActions = true
        expect(messageChanges.count == 1, "Hiding forward buttons refreshes existing messages immediately")
        // Every toggle read while laying out a bubble redraws chats already open, once per real change.
        settings.showMessageId = !settings.showMessageId
        settings.secondsInMessages = !settings.secondsInMessages
        settings.stickerSize = settings.stickerSize + 1
        settings.stickerSize = settings.stickerSize
        expect(messageChanges.count == 4, "Message display switches refresh existing messages once per change")
        settings.showMessageId = !settings.showMessageId
        settings.secondsInMessages = !settings.secondsInMessages
        settings.stickerSize = settings.stickerSize - 1
        messageChanges.count = 1
        let actionBackup = settings.exportPreferences(categories: [.appearance, .messages])
        expect(actionBackup.values["hideMessageForwardButton"] == .bool(true) && actionBackup.values["autoSelectDeleteModerationActions"] == .bool(true), "Both switches are portable")
        settings.hideMessageForwardButton = false
        settings.autoSelectDeleteModerationActions = false
        settings.applyPreferences(actionBackup.values)
        expect(settings.hideMessageForwardButton && settings.autoSelectDeleteModerationActions, "Restore invalidates both cached switch values")
        settings.applyPreferences([:], resetCategories: [.appearance, .messages])
        expect(!settings.hideMessageForwardButton && !settings.autoSelectDeleteModerationActions, "Category reset restores the opt-in defaults")
        NotificationCenter.default.removeObserver(messageObserver)
        let suite = ProcessInfo.processInfo.environment["RG_TEST_SUITE"]!
        defer {
            UserDefaults.rgTestStandard.removePersistentDomain(forName: suite + "-standard")
            UserDefaults(suiteName: suite + "-group")!.removePersistentDomain(forName: suite + "-group")
        }
        UserDefaults.rgTestStandard.set("synthetic", forKey: "api_hash")
        try Self.checkGroupMembers(settings)
        // The relocated notification setting keeps its shared-store value and legacy fallback.
        let experimentDefaults = rgSharedUserDefaults()!
        experimentDefaults.set(true, forKey: "legacyNotificationsFix")
        expect(RGNotificationExperiment.isEnabled, "Keep the debug switch's existing legacy state")
        expect(settings.exportPreferences(categories: [.notifications]).values[RGNotificationExperiment.key] == .bool(true), "Export the effective shared experiment state")
        final class RecoveryChanges: @unchecked Sendable { var value = 0; func increment() { value += 1 } }
        let recoveryChanges = RecoveryChanges()
        let recoveryObserver = NotificationCenter.default.addObserver(forName: RGNotificationExperiment.changed, object: nil, queue: nil) { _ in recoveryChanges.increment() }
        let recoveryKeys = settings.applyPreferences([RGNotificationExperiment.key: .bool(false)], publishChanges: false)
        expect(!RGNotificationExperiment.isEnabled && experimentDefaults.object(forKey: "legacyNotificationsFix") == nil, "Imported false must supersede the legacy true fallback")
        expect(recoveryChanges.value == 0, "Do not publish before the restore transaction finishes")
        settings.publishPreferenceChanges(recoveryKeys)
        expect(recoveryChanges.value == 1, "Publish the restored experiment after committing")
        RGNotificationExperiment.setEnabled(true)
        expect(settings.exportPreferences(categories: [.notifications]).values[RGNotificationExperiment.key] == .bool(true), "The moved native toggle still uses the original shared key")
        settings.applyPreferences([:], resetCategories: [.notifications])
        expect(!RGNotificationExperiment.isEnabled, "Notification category reset restores the opt-in default")
        NotificationCenter.default.removeObserver(recoveryObserver)
        expect(RGSimpleSettings.ChatListLines.allCases.map(\.rawValue).sorted() == ["1", "2"], "Only one- and two-line modes are offered")
        expect(settings.chatListLines == "2" && UserDefaults.rgTestStandard.string(forKey: "chatListLines") == "2", "Persistently migrate a removed three-line value")
        settings.chatListLines = "1"
        expect(settings.chatListLines == "1", "Keep the one-line selection")
        settings.applyPreferences(["chatListLines": .string("3")])
        expect(settings.chatListLines == "2" && UserDefaults.rgTestStandard.string(forKey: "chatListLines") == "2", "Old backups must not restore an unsupported line mode")
        expect(settings.exportPreferences(categories: [.appearance]).values["chatListLines"] == .string("2"), "Export must not retain the removed three-line value")
        settings.chatListLines = "2"
        expect(!settings.messageSummaryEnabled, "Summary actions must be opt-in")
        settings.messageSummaryEnabled = true
        expect(!settings.automaticallyRevealSpoilers, "Spoilers must remain concealed by default")
        settings.automaticallyRevealSpoilers = true
        expect(!settings.antiRevokeIgnoreBots, "Bot exclusion must preserve existing retention behavior until enabled")
        settings.antiRevokeIgnoreBots = true
        expect(UserDefaults(suiteName: suite + "-group")!.bool(forKey: "antiRevokeIgnoreBots"), "Bot exclusion must reach extension deletion processing")
        settings.panguSpacing = false
        settings.defaultOutgoingFormatting = "none"
        settings.fontFamily = "inter"
        settings.messageFilterRules = [RGMessageFilterRule(pattern: "spam", isEnabled: false)]
        expect(!settings.networkPolicy.dohEnabled && settings.networkPolicy.ipVersion == .automatic, "Custom DNS must be opt-in")
        expect(!RGNetworkPolicy.validEndpoint("http://example.com/dns-query") && !RGNetworkPolicy.validEndpoint("https://name:password@example.com/dns-query") && !RGNetworkPolicy.validEndpoint("https://example.com/dns-query#fragment"), "DoH requires a credential-free HTTPS endpoint")
        expect(RGNetworkPolicy.validEndpoint("https://example.com/dns-query"), "Valid HTTPS DoH endpoint")
        settings.networkPolicy = RGNetworkPolicy(dohEnabled: true, endpoint: "https://example.com/dns-query", ipVersion: .ipv6)
        expect(RGNetworkPolicy(defaults: UserDefaults(suiteName: suite + "-group")!).ipVersion == .ipv6, "Transport preference must reach the extension")
        let group = UserDefaults(suiteName: suite + "-group")!
        settings.localDNSForProxyHost = true
        expect(!settings.networkPolicy.dohEnabled && settings.localDNSForProxyHost && !group.bool(forKey: "customDoHEnabled") && group.bool(forKey: "localDNSForProxyHost"), "System DNS must disable DoH in both backing stores")
        settings.networkPolicy = RGNetworkPolicy(dohEnabled: true, endpoint: "https://example.com/dns-query", ipVersion: .ipv6)
        expect(!settings.localDNSForProxyHost && !group.bool(forKey: "localDNSForProxyHost"), "DoH must disable system DNS in both backing stores")
        settings.applyPreferences(["customDoHEnabled": .bool(true), "localDNSForProxyHost": .bool(true)])
        expect(settings.networkPolicy.dohEnabled && !settings.localDNSForProxyHost && !group.bool(forKey: "localDNSForProxyHost"), "Conflicting imported DNS choices must normalize before reconnect")
        expect(RGNetworkPolicy(dohEnabled: true, endpoint: "bad").effectiveEndpoint == "invalid-doh-endpoint", "Invalid enabled DoH must fail closed, not silently downgrade")
        for version in RGNetworkPolicy.IPVersion.allCases {
            var policy = settings.networkPolicy; policy.ipVersion = version; policy.disableBackupAddresses = true
            for mode in RGNetworkPolicy.DNSMode.allCases {
                policy.dnsMode = mode; settings.networkPolicy = policy
                expect(settings.networkPolicy == policy && RGNetworkPolicy(defaults: group) == policy, "All five IP policies and three DNS modes must persist to both stores")
            }
        }
        expect(RGNetworkPolicy.IPVersion.ipv4.rawValue == 4 && RGNetworkPolicy.IPVersion.ipv6.rawValue == 6, "Existing preferred-mode values must retain their meaning")
        expect(!settings.revokedMarkerDimMessages, "Dimming is opt-in")
        settings.revokedMarkerDimMessages = true
        settings.revokedMarker = RGRevokedMarker(style: .text, text: "  test\n撤回  ", color: "aabbCC")
        expect(settings.revokedMarker == RGRevokedMarker(style: .text, text: "test撤回", color: "#AABBCC"), "Marker text and color must normalize before storage")
        expect(RGRevokedMarker(style: .text).label(defaultText: "Deleted") == "Deleted" && RGRevokedMarker(style: .none).label(defaultText: "Deleted") == nil, "Blank text uses localization; hidden marker adds no prefix")
        expect(RGRevokedMarker.rgb("#000000") == 0 && RGRevokedMarker.rgb("#12345Z") == nil, "Black is valid; malformed marker colors are rejected")
        expect(RGRevokedMarker.normalizedText("a\u{202e}b") == "ab" && RGRevokedMarker.normalizedText(String(repeating: "哈", count: 30)).count == 24, "Marker text must not inject control characters or unbounded timestamp text")
        settings.summaryLLMModel = "independent-model"; settings.summaryLLMPrompt = "summary @text"
        expect(settings.translationLLMModel.isEmpty && settings.translationLLMPrompt != settings.summaryLLMPrompt, "Summary and translation must have independent configuration")
        let backup = settings.exportPreferences(categories: Set(RGBackupCategory.allCases))
        expect(backup.values["api_hash"] == nil && backup.values["status"] == nil && backup.values["primaryUserId"] == nil, "Export must include allowlisted preferences only")
        expect(backup.selectedValues(categories: [.messages])["automaticallyRevealSpoilers"] == .bool(true), "Spoiler display must persist in message settings backups")
        expect(backup.selectedValues(categories: [.privacy])["antiRevokeIgnoreBots"] == .bool(true), "Bot exclusion belongs in privacy backups")
        expect(backup.selectedValues(categories: [.privacy])["revokedMarkerDimMessages"] == .bool(true), "Revoked opacity belongs in privacy backups")
        let decoded = try RGSettingsBackup.decode(backup.encoded())
        expect(decoded.values == backup.values, "All exported defaults must round-trip with correct types")
        settings.fontFamily = "lora"
        settings.automaticallyRevealSpoilers = false
        settings.antiRevokeIgnoreBots = false
        settings.revokedMarkerDimMessages = false
        settings.panguSpacing = true
        settings.messageFilterRules = [RGMessageFilterRule(pattern: "different")]
        _ = settings.messageFilterRules; _ = settings.fontFamily
        let generation = settings.contentFilterGeneration
        settings.applyPreferences(decoded.values)
        expect(settings.automaticallyRevealSpoilers, "Restore must immediately reload the spoiler display preference")
        expect(settings.antiRevokeIgnoreBots && UserDefaults(suiteName: suite + "-group")!.bool(forKey: "antiRevokeIgnoreBots"), "Restore must update bot exclusion in shared preferences")
        expect(settings.messageSummaryEnabled && settings.summaryLLMModel == "independent-model", "Summary preferences must round-trip")
        expect(settings.revokedMarker.text == "test撤回" && settings.revokedMarker.color == "#AABBCC" && settings.revokedMarkerDimMessages, "Marker preferences must restore from backups")
        expect(settings.fontFamily == "inter" && !settings.panguSpacing, "Restore must invalidate cached wrappers immediately")
        expect(settings.messageFilterRules.count == 1 && !settings.messageFilterRules[0].isEnabled && settings.contentFilterGeneration > generation, "Restore must invalidate derived filter caches")
        settings.setChatPreferences(RGChatPreferences(formatting: "bold", panguSpacing: true), accountId: 1, peerId: 5)
        expect(settings.defaultOutgoingFormat(accountId: 1, peerId: 5) == .bold && settings.panguSpacing(accountId: 1, peerId: 5), "Chat overrides must affect the selected account/chat")
        expect(settings.defaultOutgoingFormat(accountId: 2, peerId: 5) == .none && !settings.panguSpacing(accountId: 2, peerId: 5), "Another account must retain global preferences")
        settings.setChatPreferences(RGChatPreferences(), accountId: 1, peerId: 5)
        expect(settings.chatPreferencesSnapshot.isEmpty, "Resetting an override must remove stale cached chat preferences")
        let oldPreferences = try JSONDecoder().decode(RGChatPreferences.self, from: Data("{\"formatting\":\"bold\"}".utf8))
        expect(oldPreferences.adFiltering == nil, "Old preferences must inherit the automatic ad filter")
        let filterGeneration = settings.contentFilterGeneration
        settings.setChatPreferences(RGChatPreferences(adFiltering: false), accountId: 1, peerId: 5)
        expect(settings.chatPreferences(accountId: 1, peerId: 5).adFiltering == false && settings.contentFilterGeneration > filterGeneration, "Channel ad opt-out must persist and refresh visible messages")
        expect(settings.chatPreferences(accountId: 2, peerId: 5).adFiltering == nil, "Channel ad opt-out must be account-scoped")
        let channelBackup = settings.exportPreferences(categories: [.messages])
        settings.setChatPreferences(RGChatPreferences(), accountId: 1, peerId: 5)
        settings.applyPreferences(channelBackup.values)
        expect(settings.chatPreferences(accountId: 1, peerId: 5).adFiltering == false, "Channel ad opt-out must survive settings backup restore")
        settings.setChatPreferences(RGChatPreferences(), accountId: 1, peerId: 5)
        settings.applyPreferences(["downloadSpeedBoost": .string("maximum")])
        expect(settings.downloadSpeedBoost == "medium", "Restore must never reintroduce the removed maximum download tier")
        settings.applyPreferences([:], resetCategories: [.appearance])
        expect(settings.fontFamily == "system" && settings.defaultOutgoingFormatting == "none", "Category reset must restore its defaults while preserving other categories")
        settings.applyPreferences([:], resetCategories: [.messages])
        expect(!settings.messageSummaryEnabled, "Reset must remove summary actions")
        expect(!settings.automaticallyRevealSpoilers, "Reset must restore concealed spoilers instead of keeping an automatic reveal")
        let selected = decoded.selectedValues(categories: [.media])
        expect(!selected.isEmpty && selected.keys.allSatisfy { RGSettingsBackup.category(for: $0) == .media }, "Import preview category selection must constrain writes")
        let bad = RGSettingsBackup(values: ["tabBarWidthPercent": .integer(Int64.max)])
        do { _ = try RGSettingsBackup.decode(bad.encoded()); fatalError("Out-of-range settings must be rejected") } catch {}
        do { _ = try RGSettingsBackup.decode(Data(repeating: 0, count: RGSettingsBackup.maximumBytes + 1)); fatalError("Oversized backup must be rejected") } catch {}
        settings.applyPreferences([:], resetCategories: [.media])
        expect(!settings.networkPolicy.disableBackupAddresses && !RGNetworkPolicy(defaults: group).disableBackupAddresses, "Backup discovery reset must reach extensions")
        expect(!settings.networkPolicy.dohEnabled && RGNetworkPolicy(defaults: UserDefaults(suiteName: suite + "-group")!).ipVersion == .automatic, "Transport reset must update the extension too")
        settings.applyPreferences([:], resetCategories: [.privacy])
        expect(!settings.antiRevokeIgnoreBots && !UserDefaults(suiteName: suite + "-group")!.bool(forKey: "antiRevokeIgnoreBots"), "Privacy reset must restore bot retention in the app and extension")
        expect(settings.revokedMarker == RGRevokedMarker() && !settings.revokedMarkerDimMessages, "Reset restores the original icon marker at full opacity")
        Self.checkIconSwitching()
        let hide = RGMessageFilterRule(pattern: "spam")
        let keep = RGMessageFilterRule(pattern: "approved", isException: true)
        expect(RGNotificationFilterPolicy.shouldHide(text: "spam", senderId: 3, peerId: 5, isIncoming: true, rules: [hide], hiddenSenders: [], disabledChats: []), "Notifications must use the same keyword rules")
        expect(!RGNotificationFilterPolicy.shouldHide(text: "spam approved", senderId: 3, peerId: 5, isIncoming: true, rules: [hide, keep], hiddenSenders: [], disabledChats: []), "Notification whitelist must override keyword hides")
        expect(RGNotificationFilterPolicy.shouldHide(text: "approved", senderId: 3, peerId: 5, isIncoming: true, rules: [keep], hiddenSenders: [3], disabledChats: [5]), "Hidden senders must remain hidden in notifications")
        expect(!RGNotificationFilterPolicy.shouldHide(text: "spam", senderId: 3, peerId: 5, isIncoming: false, rules: [hide], hiddenSenders: [3], disabledChats: []), "Outgoing content must not be filtered as a new-message push")
        let stats = RGTransferStatistics()
        stats.recordReceived(byteCount: 1000, now: 10)
        stats.recordReceived(byteCount: 1000, now: 11)
        expect(stats.snapshot(now: 12).receivedBytes == 2000 && abs(stats.snapshot(now: 12).bytesPerSecond - 2000.0 / 3.0) < 0.001, "Transfer rate must use the fixed three-second window")
        expect(stats.snapshot(now: 20).bytesPerSecond == 0 && stats.snapshot(now: 20).receivedBytes == 2000, "Idle rate must fall to zero while cumulative bytes remain")
        let reveal = RGTemporaryRevealState()
        let first = reveal.begin(accountId: 1, peerId: 5, seconds: 10, now: 100)
        expect(reveal.visiblePeerIds(accountId: 1, now: 105) == [5] && reveal.visiblePeerIds(accountId: 2, now: 105).isEmpty, "Temporary recovery must be scoped to the account")
        let replacement = reveal.begin(accountId: 1, peerId: 5, seconds: 10, now: 105)
        expect(!reveal.end(accountId: 1, peerId: 5, ticket: first) && reveal.visiblePeerIds(accountId: 1, now: 111) == [5], "An old expiration callback must not end a newer reveal")
        expect(reveal.visiblePeerIds(accountId: 1, now: 116).isEmpty && reveal.end(accountId: 1, peerId: 5, ticket: replacement), "Recovery must expire and retain safe ticket cleanup")
        let originalMenuOrder = settings.contextMenuOrder
        let initialMenu = settings.availableContextMenuItems(accountPeerId: 111)
        expect(initialMenu.contains(.copy) && !initialMenu.contains(.editSuggestedPostPrice) && !initialMenu.contains(.sendLogs), "Customization must start with implemented regular actions, not rare/diagnostic placeholders")
        settings.recordAvailableContextMenuItems([.editSuggestedPostPrice, .sendLogs, .sendMoney], accountPeerId: 111)
        expect(settings.availableContextMenuItems(accountPeerId: 111).contains(.editSuggestedPostPrice), "A conditional menu item must appear after it is actually generated")
        expect(!settings.availableContextMenuItems(accountPeerId: 111).contains(.sendLogs) && !settings.availableContextMenuItems(accountPeerId: 111).contains(.sendMoney), "Diagnostics and wallet actions must stay out of customization")
        expect(!settings.availableContextMenuItems(accountPeerId: 222).contains(.editSuggestedPostPrice), "Another account must not inherit unavailable conditional menu items")
        settings.contextMenuOrder = [.copy, .viewStats, .reply]
        settings.reorderVisibleContextMenuItems([.reply, .copy])
        expect(Array(settings.contextMenuOrder.prefix(3)) == [.reply, .viewStats, .copy], "Reordering visible items must preserve the position of hidden actions")
        settings.contextMenuOrder = originalMenuOrder
        expect(!settings.autoInlineBotEnabled, "Automatic external queries must be opt-in")
        for key in ["features.chatToolsEnabled", "features.chatSearchFieldAtBottom", "features.bottomUpChatSearchResults"] {
            expect(RGSettingsBackup(values: [key: .bool(true)]).values[key] == nil, "Retired chat tools and search modes must not return through backups")
        }
        let originalPangu = settings.panguSpacing
        settings.enablePanguOnSending = true
        expect(settings.panguSpacing, "The grouped sending toggle must use the existing stored preference")
        settings.enablePanguOnEditing = true
        settings.enablePanguOnReceiving = false
        let panguBackup = settings.exportPreferences(categories: [.messages])
        expect(panguBackup.values["panguSpacing"] == .bool(true) && panguBackup.values["features.enablePanguOnEditing"] == .bool(true) && panguBackup.values["features.enablePanguOnReceiving"] == .bool(false), "Three grouped controls remain independently backed up")
        settings.applyPreferences(["panguSpacing": .bool(false), "features.enablePanguOnEditing": .bool(false), "features.enablePanguOnReceiving": .bool(true)])
        expect(!settings.enablePanguOnSending && !settings.enablePanguOnEditing && settings.enablePanguOnReceiving, "Restoring grouped Pangu settings must retain independent values")
        settings.panguSpacing = originalPangu
        settings.rememberLastFolder = true
        expect(settings.chatListStartupFolderModeValue == .last, "Existing remember-last choice remains effective before selecting a startup mode")
        settings.rememberLastFolder = false
        settings.chatListSwipeAction = "switch"
        expect(settings.chatListSwipeActionMode.allowsFolderSwitch && !settings.chatListSwipeActionMode.allowsQuickActions && !settings.disableChatSwipeOptions, "Folder-only gestures preserve the legacy master state")
        settings.chatListSwipeAction = "none"
        expect(!settings.chatListSwipeActionMode.allowsFolderSwitch && !settings.chatListSwipeActionMode.allowsQuickActions && settings.disableChatSwipeOptions, "Disabled gestures must agree across old/new paths")
        settings.chatListSwipeAction = "both"
        settings.setChatListStartupSpecificFolderId(27, accountPeerId: 111)
        settings.setChatListStartupSpecificFolderId(35, accountPeerId: 222)
        expect(settings.chatListStartupSpecificFolderId(accountPeerId: 111) == 27 && settings.chatListStartupSpecificFolderId(accountPeerId: 222) == 35, "Fixed startup folders are isolated by account")
        settings.chatListStartupFolderMode = "specific"
        expect(!settings.rememberLastFolder && settings.chatListStartupFolderModeValue == .specific, "An explicit startup mode must update the legacy fallback")
        settings.chatListStartupFolderMode = "invalid"
        expect(settings.chatListStartupFolderModeValue == .specific, "Invalid startup modes must not overwrite the saved selection")
        settings.chatListFolderTabDisplayMode = "both"
        settings.communityAvatarTapAction = "arrow"
        settings.videoPIPSwipeDirection = "none"
        settings.textStyleMenuPosition = .last
        settings.textStyleMenuItemOrder = [.bold, .link]
        settings.ghostDontSendTyping = false
        settings.ghostDontSendOnline = false
        settings.hidePrivateChatActivities = true
        expect(!settings.ghostDontSendTyping && !settings.ghostDontSendOnline, "Hiding incoming activity must not enable outgoing Ghost Mode")
        settings.ghostDontSendTyping = true
        settings.hidePrivateChatActivities = false
        expect(settings.ghostDontSendTyping && !settings.hidePrivateChatActivities, "Ghost Mode must remain independent of local activity presentation")
        settings.hideSavedAndArchivedMessagesInList = true
        settings.enablePanguOnReceiving = true
        settings.setGroupProfileSettingItemVisible(.permissions, visible: true)
        settings.setTextStyleMenuItemEnabled(.bold, enabled: true)
        let featuresBackup = settings.exportPreferences(categories: Set(RGBackupCategory.allCases))
        expect(featuresBackup.values["features.hideSavedAndArchivedMessagesInList"] == .bool(true) && featuresBackup.values["features.textStyleMenu.enabled"] == .string("bold"), "New privacy and composer choices participate in normal backups")
        expect(settings.exportPreferences(categories: [.privacy]).values["features.hideSavedAndArchivedMessagesInList"] == .bool(true) && settings.exportPreferences(categories: [.appearance]).values["features.hideSavedAndArchivedMessagesInList"] == nil, "Privacy enhancements must stay in the selected backup category")
        expect(featuresBackup.values["features.startupFolders"] == .dictionary(["111": "27", "222": "35"]), "Fixed-folder account mapping must survive settings backup")
        for name in ["reza-settings.json", "Reza-Settings 2.JSON", "regram-settings.json", "Regram-Settings 2.JSON", "regram-settings (3).json"] {
            expect(RGSettingsBackup.isExportFileName(name), "Recognize settings export copies by filename")
        }
        for name in ["settings.json", "data.json", "regram-message-filter.json", "regram-settings.json.exe", "regram-settings.txt"] {
            expect(!RGSettingsBackup.isExportFileName(name), "Unrelated attachments must not expose the settings-import action")
        }
        let importDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: importDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: importDirectory) }
        let importFile = importDirectory.appendingPathComponent(RGSettingsBackup.filename)
        try featuresBackup.encoded().write(to: importFile)
        let fileBackup = try RGSettingsBackup.read(from: importFile)
        expect(fileBackup.values == featuresBackup.values, "Chat attachments and document picker use the same validated import reader")
        try Data(repeating: 0, count: RGSettingsBackup.maximumBytes + 1).write(to: importFile)
        do { _ = try RGSettingsBackup.read(from: importFile); fatalError("Oversized attachment must be rejected before reading JSON") } catch {}
        try Data("{}".utf8).write(to: importFile)
        do { _ = try RGSettingsBackup.read(from: importFile); fatalError("Malformed settings must not reach restore") } catch {}
        let restoredFeatures = try RGSettingsBackup.decode(featuresBackup.encoded())
        expect(restoredFeatures.values == featuresBackup.values, "Configured feature values must survive the actual JSON decoder used by import")
        expect(featuresBackup.values.keys.allSatisfy { !$0.lowercased().contains("icloud") && !$0.lowercased().contains("sessionbackup") }, "Excluded cloud/session features must not enter export")
        expect(featuresBackup.values["features.chatListStartupFolderMode"] == .string("specific"), "Backup must include startup mode as well as the account mapping")
        settings.chatListStartupFolderMode = "last"
        expect(settings.rememberLastFolder, "Selecting last-folder mode keeps the fallback in sync")
        settings.applyPreferences(restoredFeatures.values, resetCategories: [.appearance])
        expect(settings.chatListStartupFolderModeValue == .specific, "Actual JSON import restores the fixed-folder startup mode")
        expect(settings.hideSavedAndArchivedMessagesInList && settings.isGroupProfileSettingItemVisible(.permissions) && settings.isTextStyleMenuItemEnabled(.bold), "Import and reset retain new feature choices")
        expect(settings.chatListStartupSpecificFolderId(accountPeerId: 111) == 27, "Import restores the per-account startup folder")
        for (key, value) in [
            "features.startupFolders": RGBackupValue.dictionary(["111": "-2"]),
            "features.chatListStartupFolderMode": .string("invalid"),
            "features.chatListSwipeAction": .string("invalid"),
            "features.chatListFolderTabDisplayMode": .bool(true),
            "features.groupProfileSettingItems": .string("permissions,invalid"),
            "features.textStyleMenu.enabled": .string("bold,invalid")
        ] {
            do { _ = try RGSettingsBackup.decode(RGSettingsBackup(values: [key: value]).encoded()); fatalError("Invalid feature backup must be rejected: \(key)") } catch {}
        }
        let oldFolders = RGSettingsBackup(values: ["rememberLastFolder": .bool(true), "features.startupFolders": .dictionary(["111": "-1"])])
        settings.applyPreferences(try RGSettingsBackup.decode(oldFolders.encoded()).values)
        expect(settings.chatListStartupFolderModeValue == .last && settings.chatListStartupSpecificFolderId(accountPeerId: 111) == -1, "Old backups retain remember-last mode and All Chats selection")
        settings.applyPreferences(["rememberLastFolder": .bool(false)])
        expect(settings.chatListStartupFolderModeValue == .telegramDefault, "Importing an old disabled flag must replace a newer explicit mode")
        let panguOriginal = "😀中文Telegram世界"
        let pangu = RGFeaturePangu.transform(panguOriginal)
        let originalRange = (panguOriginal as NSString).range(of: "Telegram")
        let mapped = RGFeaturePangu.transformRange(originalRange.location ..< (originalRange.location + originalRange.length), insertedUtf16Offsets: pangu.insertedUtf16Offsets)
        expect((pangu.text as NSString).substring(with: NSRange(location: mapped.lowerBound, length: mapped.count)) == "Telegram", "Received display spacing must preserve emoji-aware UTF-16 entity ranges")
        let restored = RGFeaturePangu.reverseTransformRange(mapped, insertedUtf16Offsets: pangu.insertedUtf16Offsets, originalLength: (panguOriginal as NSString).length)
        expect(restored == originalRange.location ..< (originalRange.location + originalRange.length), "Copying a displayed entity must recover its original range")
        let protectedText = NSMutableAttributedString(string: "中文Telegram世界")
        protectedText.addAttribute(NSAttributedString.Key("Attribute__Monospace"), value: true, range: NSRange(location: 2, length: 8))
        let protectedResult = RGFeaturePangu.transform(protectedText)
        var protectedSegments: [String] = []
        protectedResult.enumerateAttribute(NSAttributedString.Key("Attribute__Monospace"), in: NSRange(location: 0, length: protectedResult.length)) { value, range, _ in
            if value != nil { protectedSegments.append((protectedResult.string as NSString).substring(with: range)) }
        }
        expect(protectedSegments == ["Telegram"], "Pangu insertion must not alter protected code content or lose its attributes")
        try Self.checkPortableBackups(settings)
        Self.checkRefreshNotifications(settings)
        print("Settings runtime checks passed: storage/backup regressions, portable layout consistency, deferred/targeted refresh, account-scoped real-menu inventory, and reordering with hidden actions")
    }

    static func checkGroupMembers(_ settings: RGSimpleSettings) throws {
        expect(settings.groupHiddenSenders.isEmpty && settings.groupNotificationSenders.isEmpty, "Member controls are opt-in")
        let generation = settings.contentFilterGeneration
        settings.setGroupMemberHidden(accountId: 11, groupId: 21, senderId: 31, hidden: true)
        settings.setGroupMemberHidden(accountId: 12, groupId: 21, senderId: 32, hidden: true)
        settings.setGroupMemberReminder(accountId: 11, groupId: 21, senderId: 31, enabled: true)
        let selection = settings.groupHiddenSenders
        expect(selection.senderIds(accountId: 11, groupId: 21) == [31] && selection.senderIds(accountId: 11, groupId: 22).isEmpty, "Selections must stay in the chosen group")
        expect(!selection.contains(accountId: 12, groupId: 21, senderId: 31) && settings.blockedPeerIds.isEmpty, "Scoped hiding must not alter another account or the global hidden list")
        expect(settings.contentFilterGeneration > generation, "A scoped update must invalidate history and preview verdicts")
        let backup = try RGSettingsBackup.decode(settings.exportPreferences(categories: [.privacy, .notifications]).encoded())
        expect(backup.values["groupHiddenSenders"] == .strings(selection.stored), "Backup must retain scoped member identities")
        expect(RGSettingsBackup.category(for: "groupNotificationSenders") == .notifications && RGSettingsBackup.category(for: "groupHiddenSenders") == .privacy, "The two controls belong to their own backup categories")

        func reminder(_ preferences: RGGroupMemberReminderPreferences, accountId: Int64 = 11, groupId: Int64 = 21, senderId: Int64? = 31, incoming: Bool = true, isGroup: Bool = true, isService: Bool = false, isImported: Bool = false, text: String = "") -> Bool {
            preferences.shouldRemind(accountId: accountId, groupId: groupId, senderId: senderId, isIncoming: incoming, isGroup: isGroup, isService: isService, isImported: isImported, text: text)
        }
        expect(!reminder(settings.groupMemberReminderPreferences), "Hiding must win over a selected member reminder")
        settings.setGroupMemberHidden(accountId: 11, groupId: 21, senderId: 31, hidden: false)
        let preferences = settings.groupMemberReminderPreferences
        expect(reminder(preferences), "Media-only posts by a selected member must qualify")
        expect(!reminder(preferences, accountId: 12) && !reminder(preferences, groupId: 22) && !reminder(preferences, senderId: 32), "Reminders must isolate account, group and sender")
        expect(!reminder(preferences, senderId: nil) && !reminder(preferences, senderId: 11), "Missing and self authors must not qualify")
        expect(!reminder(preferences, incoming: false) && !reminder(preferences, isGroup: false) && !reminder(preferences, isService: true) && !reminder(preferences, isImported: true), "Outgoing, private, service and historical imports must not alert")
        settings.blockedPeerIds = [31]
        expect(!reminder(settings.groupMemberReminderPreferences), "Global hiding also wins over reminders")
        settings.blockedPeerIds = []
        settings.messageFilterRules = [RGMessageFilterRule(pattern: "spam")]
        expect(!reminder(settings.groupMemberReminderPreferences, text: "spam"), "Keyword filtering must not be bypassed by special alerts")
        settings.messageFilterDisabledPeerIds = [21]
        expect(reminder(settings.groupMemberReminderPreferences, text: "spam"), "A disabled per-chat keyword filter permits reminders")
        settings.setGroupMemberHidden(accountId: 11, groupId: 21, senderId: 31, hidden: true)
        expect(RGNotificationFilterPolicy.shouldHide(text: "", senderId: 31, peerId: 21, isIncoming: true, rules: [], hiddenSenders: [], disabledChats: [21], accountId: 11, groupHiddenSenders: settings.groupHiddenSenders), "Disabling keyword filtering must not disable scoped sender hiding")

        let extensionDefaults = rgSharedUserDefaults()!
        expect(!reminder(RGGroupMemberReminderPreferences(defaults: extensionDefaults)), "The extension must see the scoped block")
        settings.applyPreferences([:], resetCategories: [.privacy])
        expect(settings.groupHiddenSenders.isEmpty && reminder(RGGroupMemberReminderPreferences(defaults: extensionDefaults)), "Privacy reset refreshes hiding while keeping the separate reminder category")
        settings.applyPreferences([:], resetCategories: [.notifications])
        expect(settings.groupNotificationSenders.isEmpty && !reminder(RGGroupMemberReminderPreferences(defaults: extensionDefaults)), "A reused extension snapshot must see newly disabled reminders")
        settings.applyPreferences(backup.values)
        expect(settings.groupHiddenSenders == selection && !reminder(settings.groupMemberReminderPreferences), "Restore must invalidate both settings caches")
        do {
            _ = try RGSettingsBackup.decode(RGSettingsBackup(values: ["groupHiddenSenders": .strings(["11:21:invalid"])]).encoded())
            fatalError("Malformed member identities must be rejected during import")
        } catch RGSettingsBackup.ValidationError.invalidValue("groupHiddenSenders") { }
        expect(RGGroupMemberSelection(stored: ["bad", "11:21:31", "11:21:31"]).stored == ["11:21:31"], "Malformed stored identities are ignored and duplicates normalized")
        settings.applyPreferences([:], resetCategories: [.privacy, .notifications])
    }

    static func checkRefreshNotifications(_ settings: RGSimpleSettings) {
        final class Count { var value = 0 }
        let pangu = Count(), links = Count(), input = Count(), share = Count()
        let center = NotificationCenter.default
        let observers = [
            center.addObserver(forName: RGSimpleSettings.featureMessagePresentationDidChange, object: nil, queue: nil) { _ in pangu.value += 1 },
            center.addObserver(forName: RGLinkPreviewRules.didChangeNotification, object: nil, queue: nil) { _ in links.value += 1 },
            center.addObserver(forName: RGSimpleSettings.inputSettingsDidChange, object: nil, queue: nil) { _ in input.value += 1 },
            center.addObserver(forName: RGSimpleSettings.shareSettingsDidChange, object: nil, queue: nil) { _ in share.value += 1 }
        ]
        defer { observers.forEach(center.removeObserver) }
        settings.sendWithReturnKey = !settings.sendWithReturnKey
        settings.showFoldersInShareSheet = !settings.showFoldersInShareSheet
        expect(input.value == 1 && share.value == 1, "Manual input/share changes refresh existing views")
        input.value = 0; share.value = 0
        let keys = settings.applyPreferences(["features.enablePanguOnReceiving": .bool(true), "fixLinkPreviews": .bool(true), "linkPreviewXHost": .string("fxtwitter.com"), "sendWithReturnKey": .bool(true), "features.showFoldersInShareSheet": .bool(true)], publishChanges: false)
        expect(pangu.value == 0 && links.value == 0 && input.value == 0 && share.value == 0, "Deferred imports must not refresh before the account transaction commits")
        settings.publishPreferenceChanges(keys)
        expect(pangu.value == 1 && links.value == 1 && input.value == 1 && share.value == 1, "One committed import publishes each affected surface once")
        settings.applyPreferences([:], resetCategories: [.messages])
        expect(pangu.value == 2 && links.value == 2 && input.value == 2 && share.value == 1, "Reset refreshes message presentation, previews and input without touching sharing")
        settings.applyPreferences([:], resetCategories: [.appearance])
        expect(share.value == 2 && !settings.showFoldersInShareSheet, "Appearance reset immediately removes sharing folders")
    }

    static func checkPortableBackups(_ settings: RGSimpleSettings) throws {
        let phone = RGBottomBarSettings(automaticWidth: false, bottomItems: [.settings, .chats], hiddenItems: [.contacts, .calls], showLabels: true, height: .compact, buttonWidthFillRatio: 65, searchMode: .button)
        let source = RGSettingsBackup(values: [
            "bottomBarLayout": .dictionary(phone.storedValues), "hideTabBar": .bool(true),
            "showTabNames": .bool(false), "native.showContactsTab": .bool(true), "native.showCallsTab": .bool(true)
        ])
        let decoded = try RGSettingsBackup.decode(source.encoded())
        expect(decoded.values["hideTabBar"] == .bool(false) && decoded.values["showTabNames"] == .bool(true), "Portable layout must override contradictory legacy UI flags")
        expect(decoded.values["native.showContactsTab"] == .bool(false) && decoded.values["native.showCallsTab"] == .bool(false), "Native controllers must match the imported layout")
        settings.applyPreferences(decoded.values)
        expect(settings.bottomBarSettings == phone && !settings.hideTabBar && settings.showTabNames, "Restoring on another device must use one coherent navigation state")
        expect(RGTabBarLayoutPolicy.width(containerWidth: 1024, itemCount: 2, percent: 65) > RGTabBarLayoutPolicy.width(containerWidth: 390, itemCount: 2, percent: 65), "The restored percentage must adapt to destination geometry")

        final class Counts: @unchecked Sendable { var layout = 0; var fonts = 0; var network = 0; var media = 0 }
        let counts = Counts(), center = NotificationCenter.default
        let observers = [
            center.addObserver(forName: RGTabBarLayoutPolicy.settingsChanged, object: nil, queue: nil) { _ in counts.layout += 1 },
            center.addObserver(forName: RGFontConfiguration.settingsChanged, object: nil, queue: nil) { _ in counts.fonts += 1 },
            center.addObserver(forName: RGNetworkPolicy.didChange, object: nil, queue: nil) { _ in counts.network += 1 },
            center.addObserver(forName: RGMediaLoadingPolicy.settingsChanged, object: nil, queue: nil) { _ in counts.media += 1 }
        ]
        defer { observers.forEach(center.removeObserver) }
        let filterGeneration = settings.contentFilterGeneration
        let keys = settings.applyPreferences(["bottomBarLayout": .dictionary(phone.storedValues)], publishChanges: false)
        expect(counts.layout == 0 && counts.fonts == 0 && counts.network == 0, "UI refresh must wait until the native preference transaction completes")
        settings.publishPreferenceChanges(keys)
        expect(counts.layout == 1 && counts.fonts == 0 && counts.network == 0, "A layout restore must publish once without rebuilding fonts or reconnecting transport")
        settings.applyPreferences(["mediaLoadingExperiment": .bool(true)])
        expect(counts.media == 1 && counts.layout == 1 && counts.fonts == 0, "Media restore must notify active loading without unrelated redraws")
        expect(settings.contentFilterGeneration == filterGeneration, "Layout and media restores must preserve the history filter cache generation")
        settings.applyPreferences(["showTabNames": .bool(true), "hideTabBar": .bool(true), "native.showCallsTab": .bool(false)])
        expect(!settings.bottomBarSettings.isBottomBarVisible && settings.bottomBarSettings.showLabels && !settings.bottomBarSettings.isVisible(.calls), "Legacy-only backups must still update the portable layout")
        settings.applyPreferences(["native.showContactsTab": .bool(true), "native.showCallsTab": .bool(true)], resetCategories: [.appearance])
        expect(settings.bottomBarSettings == RGBottomBarSettings(), "Reset must not rebuild a hidden phone layout from the destination's previous values")
    }
    static func checkIconSwitching() {
        expect(RGAppIconNames.canonicalName("SGSilver") == nil && RGAppIconNames.canonicalName("RGAnime") == nil && RGAppIconNames.canonicalName("RGCatCalico") == "RGCatCalico" && RGAppIconNames.canonicalName("RGGathering") == "RGGathering", "Removed artwork falls back to primary while the new alternate survives")
        let settings = RGSimpleSettings.shared
        let originalBadge = settings.customAppBadge
        let originalBadgeEnabled = settings.screenshotBadgeEnabled
        settings.customAppBadge = "SkyAppBadge"
        expect(settings.customAppBadge == RGAppBadgeNames.defaultName, "Removed badge selections fall back immediately")
        settings.customAppBadge = RGAppBadgeNames.alternateName
        expect(settings.customAppBadge == RGAppBadgeNames.alternateName, "The new alternate badge persists")
        let oldBadgeBackup = RGSettingsBackup(values: ["customAppBadge": .string("Components/AppBadge")])
        expect(oldBadgeBackup.values["customAppBadge"] == .string(RGAppBadgeNames.defaultName), "Legacy badge backups normalize to current artwork")
        expect(oldBadgeBackup.values["screenshotBadgeEnabled"] == .bool(true), "Visible styles in older backups enable the badge")
        for name in ["RegramAppBadge", "RGAzureBadge", "RGJadeBadge", "RGGatheringBadge"] {
            RGSimpleSettings.shared.customAppBadge = name
            expect(RGSimpleSettings.shared.customAppBadge == RGAppBadgeNames.defaultName, "Retired Regram badges fall back to default")
        }
        for name in ["RGRezaBadge", "ZhiqiuAppBadge"] {
            RGSimpleSettings.shared.customAppBadge = name
            expect(RGSimpleSettings.shared.customAppBadge == name, "Retained badges persist")
            let backup = RGSettingsBackup(values: ["customAppBadge": .string(name)])
            expect(backup.values["customAppBadge"] == .string(name), "Backups retain available badge styles")
        }
        settings.screenshotBadgeEnabled = false
        let disabledBadgeValues = settings.exportPreferences(categories: [.appearance]).values.filter {
            $0.key == "screenshotBadgeEnabled" || $0.key == "customAppBadge"
        }
        settings.screenshotBadgeEnabled = true
        settings.customAppBadge = RGAppBadgeNames.defaultName
        settings.applyPreferences(disabledBadgeValues)
        expect(!settings.screenshotBadgeEnabled && settings.customAppBadge == "ZhiqiuAppBadge", "Backup restores both visibility and the last style")
        settings.screenshotBadgeEnabled = true
        expect(settings.customAppBadge == "ZhiqiuAppBadge", "Turning the badge back on preserves the last style")
        settings.applyPreferences(["customAppBadge": .string("hidden")])
        expect(!settings.screenshotBadgeEnabled && settings.customAppBadge == RGAppBadgeNames.defaultName, "An old hidden backup restores as disabled")
        settings.customAppBadge = originalBadge
        settings.screenshotBadgeEnabled = originalBadgeEnabled
        var actual: String?; var applies: [(String?, (Bool) -> Void)] = []; var timeouts: [() -> Void] = []; var updates = 0; var results: [Bool] = []
        let coordinator = RGAppIconSwitchCoordinator(current: { actual }, apply: { applies.append(($0, $1)) }, changed: { updates += 1 }, schedule: { _, action in timeouts.append(action) })
        coordinator.request("RGBlack") { results.append($0) }
        coordinator.request("RGWhite") { results.append($0) }
        coordinator.request("RGGold") { results.append($0) }
        expect(applies.count == 1 && results == [true], "Concurrent taps must queue only the latest requested icon")
        actual = "RGBlack"; applies[0].1(true)
        expect(applies.count == 2 && applies[1].0 == "RGGold", "Finish the active request before applying the newest tap")
        actual = "RGGold"; applies[1].1(true)
        coordinator.request("RGGold") { results.append($0) }
        expect(applies.count == 2 && results.allSatisfy { $0 }, "Selecting the active icon must complete without a UIKit request")
        coordinator.request("RGWhite") { results.append($0) }; applies[2].1(true)
        expect(results.last == true && coordinator.currentIconName == "RGWhite", "A successful UIKit completion must not be rejected because its getter still returns the old icon")
        coordinator.request("RGPro") { results.append($0) }; timeouts.last?()
        expect(results.last == false, "Interrupted callbacks must release the request lock")
        coordinator.request(nil) { results.append($0) }
        let count = results.count; applies[3].1(false)
        expect(results.count == count, "Late callbacks must not complete a newer request")
        actual = nil; applies[4].1(true); coordinator.resume()
        actual = "RGDefault"
        coordinator.request(nil) { results.append($0) }
        expect(applies.count == 6 && applies[5].0 == nil, "Restoring primary must replace an old alternate named Default")
        actual = nil; applies[5].1(true)
        expect(results.last == true && updates >= 5, "Restoring primary must read the system and notify all icon views")
    }

}
