import Foundation
import CoreFoundation

public enum RGBackupValue: Codable, Equatable {
    case bool(Bool), integer(Int64), number(Double), string(String), strings([String]), dictionary([String: String])
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let v = try? value.decode(Bool.self) { self = .bool(v) }
        else if let v = try? value.decode(Int64.self) { self = .integer(v) }
        else if let v = try? value.decode(Double.self), v.isFinite { self = .number(v) }
        else if let v = try? value.decode(String.self) { self = .string(v) }
        else if let v = try? value.decode([String].self) { self = .strings(v) }
        else { self = .dictionary(try value.decode([String: String].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case let .bool(v): try value.encode(v)
        case let .integer(v): try value.encode(v)
        case let .number(v): try value.encode(v)
        case let .string(v): try value.encode(v)
        case let .strings(v): try value.encode(v)
        case let .dictionary(v): try value.encode(v)
        }
    }
    public init?(propertyList: Any) {
        if let v = propertyList as? NSNumber {
            if CFGetTypeID(v) == CFBooleanGetTypeID() { self = .bool(v.boolValue) }
            else if String(cString: v.objCType).contains("f") || String(cString: v.objCType).contains("d") { guard v.doubleValue.isFinite else { return nil }; self = .number(v.doubleValue) }
            else { self = .integer(v.int64Value) }
        } else if let v = propertyList as? String { self = .string(v) }
        else if let v = propertyList as? [String] { self = .strings(v) }
        else if let v = propertyList as? [String: String] { self = .dictionary(v) }
        else { return nil }
    }
    public var propertyList: Any {
        switch self {
        case let .bool(v): return v
        case let .integer(v): return v
        case let .number(v): return v
        case let .string(v): return v
        case let .strings(v): return v
        case let .dictionary(v): return v
        }
    }
}

public enum RGBackupCategory: String, Codable, CaseIterable, Identifiable {
    case appearance, messages, privacy, translation, media, notifications
    public var id: String { self.rawValue }
    public var titleKey: String { "Backup.Category." + self.rawValue }
}

public struct RGSettingsBackup: Codable {
    public enum ValidationError: Error { case tooLarge, unsupportedVersion, invalidValue(String) }
    public let version: Int
    public let createdAt: Date
    public let values: [String: RGBackupValue]
    public static let filename = "Reza-settings.json"
    public static let maximumBytes = 2 * 1024 * 1024

    /// Shared exports may acquire a copy suffix; unrelated JSON must not get a settings action.
    public static func isExportFileName(_ filename: String) -> Bool {
        let name = filename.lowercased()
        return name.hasSuffix(".json") && (name.hasPrefix("reza-settings") || name.hasPrefix("regram-settings"))
    }

    public static func read(from url: URL) throws -> RGSettingsBackup {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maximumBytes else { throw ValidationError.tooLarge }
        return try decode(Data(contentsOf: url, options: .mappedIfSafe))
    }

    public init(values: [String: RGBackupValue], createdAt: Date = Date()) {
        self.version = 1; self.createdAt = createdAt
        var normalizedValues = values.filter { Self.category(for: $0.key) != nil }
        if case let .string(name)? = normalizedValues["customAppBadge"] {
            normalizedValues["customAppBadge"] = .string(RGAppBadgeNames.canonicalName(name))
            if normalizedValues["screenshotBadgeEnabled"] == nil {
                normalizedValues["screenshotBadgeEnabled"] = .bool(name != RGAppBadgeNames.legacyHiddenName)
            }
        }
        // A portable layout and its legacy/native flags must describe the same navigation state.
        if case let .dictionary(stored)? = normalizedValues[RGBottomBarSettings.storageKey] {
            let layout = RGBottomBarSettings(storedValues: stored)
            normalizedValues[RGBottomBarSettings.storageKey] = .dictionary(layout.storedValues)
            normalizedValues["hideTabBar"] = .bool(!layout.isBottomBarVisible)
            normalizedValues["showTabNames"] = .bool(layout.showLabels)
            normalizedValues["tabBarWidthPercent"] = .integer(Int64(layout.automaticWidth ? 0 : RGTabBarLayoutPolicy.normalizedPercent(layout.buttonWidthFillRatio)))
            normalizedValues["native.showContactsTab"] = .bool(layout.isVisible(.contacts))
            normalizedValues["native.showCallsTab"] = .bool(layout.isVisible(.calls))
        }
        self.values = normalizedValues
    }

    public static let categoryKeys: [RGBackupCategory: [String]] = [
        .appearance: ["bottomBarLayout", "showTabNames", "fontFamily", "fontChineseFamily", "fontImportedLatin", "fontImportedChinese", "fontApplyToMessages", "fontApplyToInterface", "accountColorsSaturation", "rememberLastFolder", "hideReactions", "hideMessageForwardButton", "disableScrollToNextChannel", "disableScrollToNextTopic", "disableChatSwipeOptions", "disableDeleteChatSwipeOption", "disableSnapDeletionEffect", "hideTabBar", "hideNewsTab", "hideChatListSeparators", "compactChatList", "chatListLines", "compactFolderNames", "allChatsTitleLengthOverride", "allChatsHidden", "wideChannelPosts", "secondsInMessages", "hideChannelBottomButton", "screenshotBadgeEnabled", "customAppBadge", "tabBarWidthPercent", "hideStories", "showRepostToStoryV2", "nyStyle", "stickerSize", "stickerTimestamp", "recentStickerLimit", "native.showContactsTab", "native.showCallsTab", "native.foldersAtBottom", "unlimitedPinnedChats", "recentChatsEnabled", "chooseFolderAfterJoining", "features.chatListFolderTabDisplayMode", "features.chatListSwipeAction", "features.communityAvatarTapAction", "features.groupProfileSettingItems", "features.hideFolderUnreadCount", "features.hideTopStories", "features.keepNewChatsVisibleAtTop", "features.showArchiveInFolders", "features.showFoldersInShareSheet", "features.chatListStartupFolderMode", "features.startupFolders", "features.stayAtLatestMessageAfterRefresh"],
        .messages: ["messageSummaryEnabled", "contextShowSelectFromUser", "contextShowSaveToCloud", "contextShowRestrict", "contextShowHideForwardName", "contextShowReport", "contextShowReply", "contextShowPin", "contextShowSaveMedia", "contextShowMessageReplies", "contextShowJson", "contextShowRepeatForward", "contextShowRepeatCopy", "contextShowEditHistory", "contextMenuOrder", "contextMenuDisabledItems", "mentionAsUserIdLink", "disableLinkPreview", "fixLinkPreviews", "linkPreviewXHost", "linkPreviewInstagramHost", "defaultEmojisFirst", "messageDoubleTapActionOutgoing", "messageDoubleTapAction", "messageDoubleTapActionWithoutEditPermission", "showMessageId", "automaticallyRevealSpoilers", "showForwardedMessageDate", "autoSelectDeleteModerationActions", "forceEmojiTab", "inputToolbar", "panguSpacing", "defaultOutgoingFormatting", "sendWithReturnKey", "hideRecordingButton", "disableSendAsButton", "chatPreferences", "features.autoInlineBotEnabled", "features.tapMessageRowToOpenContextMenu", "features.confirmUnpin", "features.enablePanguOnEditing", "features.enablePanguOnReceiving", "features.textStyleMenu.order", "features.textStyleMenu.enabled", "features.textStyleMenu.position"],
        .privacy: ["hidePhoneInSettings", "profileDefaultTabGroupsInCommon", "showDC", "showCreationDate", "showRegDate", "showProfileId", "showMutualContact", "confirmCalls", "messageFilterRules", "blockedPeerIds", "groupHiddenSenders", "messageFilterDisabledPeerIds", "antiRevokePeerIds", "antiRevokeDisabledPeerIds", "disableAllAds", "antiRevoke", "antiRevokeIgnoreBots", "revokedMarkerStyle", "revokedMarkerText", "revokedMarkerColor", "revokedMarkerDimMessages", "saveEditHistory", "antiAutoDelete", "antiSelfDestruct", "antiScreenshotNotification", "allowSavingProtectedContent", "allowDownloadingStories", "ghostDontReadStories", "ghostDontSendOnline", "ghostDontSendTyping", "storyStealthMode", "disableSwipeToRecordStory", "warnOnStoriesOpen", "features.hideSavedAndArchivedMessagesInList", "features.hidePrivateChatActivities", "features.disableChatAvatarStories"],
        .translation: ["sttBaseURL", "sttEndpoint", "sttModel", "sttLanguage", "sttPrompt", "summaryLLMAPIFormat", "summaryLLMBaseURL", "summaryLLMEndpoint", "summaryLLMModel", "summaryLLMPrompt", "summaryLLMTemperatureTenths", "translationLLMAPIFormat", "translationLLMBaseURL", "translationLLMEndpoint", "translationLLMModel", "translationLLMPrompt", "translationLLMUseContext", "translationLLMTemperatureTenths", "quickTranslateButton", "translationBackend", "transcriptionBackend", "outgoingLanguageTranslation"],
        .media: ["startTelescopeWithRearCam", "forceBuiltInMic", "uploadSpeedBoost", "downloadSpeedBoost", "mediaLoadingExperiment", "showMediaMetadata", "defaultVideoQuality", "customDoHEnabled", "customDoHEndpoint", "ipVersionPolicy", "disableBackupAddresses", "localDNSForProxyHost", "sendLargePhotos", "outgoingPhotoQuality", "disableGalleryCamera", "disableGalleryCameraPreview", "forceSystemSharing", "native.enableVoipTcp", "features.videoPIPSwipeDirection"],
        .notifications: ["groupNotificationSenders", "pinnedMessageNotifications", "mentionsAndRepliesNotifications", "pinnedMessageNotificationsExceptions", "mentionsAndRepliesNotificationsExceptions", "filterNotifications", "features.hideTabBarPermissionWarnings", "notificationRecoveryExperiment"]
    ]
    private static let categoriesByKey = Dictionary(RGBackupCategory.allCases.flatMap { category in
        (categoryKeys[category] ?? []).map { ($0, category) }
    }, uniquingKeysWith: { first, _ in first })
    public static func category(for key: String) -> RGBackupCategory? { categoriesByKey[key] }

    public func selectedValues(categories: Set<RGBackupCategory>) -> [String: RGBackupValue] {
        self.values.filter { Self.category(for: $0.key).map(categories.contains) == true }
    }
    public func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw ValidationError.tooLarge }
        return data
    }
    public static func decode(_ data: Data) throws -> RGSettingsBackup {
        guard data.count <= maximumBytes else { throw ValidationError.tooLarge }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(Self.self, from: data)
        guard backup.version == 1 else { throw ValidationError.unsupportedVersion }
        for (key, value) in backup.values where category(for: key) != nil {
            guard isValid(value, key: key) else { throw ValidationError.invalidValue(key) }
        }
        return RGSettingsBackup(values: backup.values, createdAt: backup.createdAt)
    }
    private static func isValid(_ value: RGBackupValue, key: String) -> Bool {
        switch key {
        case "features.chatListStartupFolderMode":
            if case let .string(v) = value { return RGFeatureChatListStartupFolderMode(rawValue: v) != nil }; return false
        case "features.chatListSwipeAction":
            if case let .string(v) = value { return RGFeatureChatListSwipeAction(rawValue: v) != nil }; return false
        case "features.chatListFolderTabDisplayMode":
            if case let .string(v) = value { return RGFeatureChatListFolderTabDisplayMode(rawValue: v) != nil }; return false
        case "features.communityAvatarTapAction":
            if case let .string(v) = value { return RGFeatureCommunityAvatarTapAction(rawValue: v) != nil }; return false
        case "features.videoPIPSwipeDirection":
            if case let .string(v) = value { return ["up", "none"].contains(v) }; return false
        case "features.textStyleMenu.position":
            if case let .string(v) = value { return RGFeatureTextStyleMenuPosition(rawValue: v) != nil }; return false
        case "features.groupProfileSettingItems":
            if case let .string(v) = value {
                return v.isEmpty || (v.utf8.count <= 2048 && v.split(separator: ",", omittingEmptySubsequences: false).allSatisfy { RGFeatureGroupProfileSettingItem(rawValue: String($0)) != nil })
            }; return false
        case "features.textStyleMenu.order", "features.textStyleMenu.enabled":
            if case let .string(v) = value {
                return v.isEmpty || (v.utf8.count <= 2048 && v.split(separator: ",", omittingEmptySubsequences: false).allSatisfy { RGFeatureTextStyleMenuItemId(rawValue: String($0)) != nil })
            }; return false
        case "features.startupFolders":
            if case let .dictionary(v) = value {
                return v.count <= 10000 && v.allSatisfy { entry in
                    Int64(entry.key) != nil && Int32(entry.value).map { $0 >= -1 } == true
                }
            }; return false
        case "revokedMarkerStyle": if case let .string(v) = value { return RGRevokedMarker.Style(rawValue: v) != nil }; return false
        case "revokedMarkerText": if case let .string(v) = value { return v.utf8.count <= 384 && v == RGRevokedMarker.normalizedText(v) }; return false
        case "revokedMarkerColor": if case let .string(v) = value { return v.isEmpty || RGRevokedMarker.rgb(v) != nil }; return false
        case "accountColorsSaturation", "outgoingPhotoQuality":
            if case let .integer(v) = value { return (0...100).contains(v) }; return false
        case "ipVersionPolicy": if case let .integer(v) = value { return [0, 1, 2, 4, 6].contains(v) }; return false
        case "customDoHEndpoint": if case let .string(v) = value { return v.isEmpty || RGNetworkPolicy.validEndpoint(v) }; return false
        case "summaryLLMTemperatureTenths", "translationLLMTemperatureTenths": if case let .integer(v) = value { return (0...10).contains(v) }; return false
        case "sttPrompt": if case let .string(v) = value { return v.utf8.count <= 16000 }; return false
        case "sttBaseURL", "sttEndpoint", "sttModel": if case let .string(v) = value { return v.utf8.count <= 2048 }; return false
        case "linkPreviewXHost", "linkPreviewInstagramHost": if case let .string(v) = value { return RGLinkPreviewRules.isValidHost(v) }; return false
        case "summaryLLMPrompt", "translationLLMPrompt": if case let .string(v) = value { return v.utf8.count <= 16000 }; return false
        case "summaryLLMAPIFormat", "translationLLMAPIFormat": if case let .string(v) = value { return v == "openai" || v == "anthropic" }; return false
        case "summaryLLMBaseURL", "summaryLLMEndpoint", "summaryLLMModel", "translationLLMBaseURL", "translationLLMEndpoint", "translationLLMModel": if case let .string(v) = value { return v.utf8.count <= 2048 }; return false
        case "stickerSize": if case let .integer(v) = value { return (0...200).contains(v) }; return false
        case "recentStickerLimit": if case let .integer(v) = value { return (1...1000).contains(v) }; return false
        case "bottomBarLayout":
            if case let .dictionary(v) = value { return v.count <= 13 && v.allSatisfy { $0.key.count < 32 && $0.value.count < 128 } }; return false
        case "tabBarWidthPercent": if case let .integer(v) = value { return v == 0 || (50...100).contains(v) }; return false
        case "groupHiddenSenders", "groupNotificationSenders":
            if case let .strings(v) = value { return RGGroupMemberSelection.isValid(stored: v) }; return false
        case "contextMenuOrder", "contextMenuDisabledItems", "blockedPeerIds", "messageFilterDisabledPeerIds", "antiRevokePeerIds", "antiRevokeDisabledPeerIds":
            if case let .strings(v) = value { return v.count <= 10000 && v.allSatisfy { $0.utf8.count <= 128 } }; return false
        case "outgoingLanguageTranslation", "pinnedMessageNotificationsExceptions", "mentionsAndRepliesNotificationsExceptions":
            if case let .dictionary(v) = value { return v.count <= 10000 && v.allSatisfy { $0.key.utf8.count <= 128 && $0.value.utf8.count <= 128 } }; return false
        case "messageFilterRules":
            if case let .string(v) = value { return (try? JSONDecoder().decode([RGMessageFilterRule].self, from: Data(v.utf8))) != nil }; return false
        case "chatPreferences":
            if case let .string(v) = value { return (try? JSONDecoder().decode([String: RGChatPreferences].self, from: Data(v.utf8))) != nil }; return false
        case "fontImportedLatin", "fontImportedChinese":
            if case let .string(v) = value { return v.isEmpty || RGFontSelection(id: v) != nil }; return false
        case "sttLanguage", "fontFamily", "fontChineseFamily", "downloadSpeedBoost", "defaultVideoQuality", "defaultOutgoingFormatting", "chatListLines", "allChatsTitleLengthOverride", "messageDoubleTapActionOutgoing", "messageDoubleTapAction", "messageDoubleTapActionWithoutEditPermission","translationBackend", "transcriptionBackend", "customAppBadge", "nyStyle", "pinnedMessageNotifications", "mentionsAndRepliesNotifications":
            if case let .string(v) = value { return v.utf8.count <= 256 }; return false
        default: if case .bool = value { return true }; return false
        }
    }
}
