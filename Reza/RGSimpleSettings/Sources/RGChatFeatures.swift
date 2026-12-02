// MARK: Regram — local chat/interface features; settings remain in the existing backup flow.
import Foundation

public final class RGFeaturePreferences {
    public static let shared = RGFeaturePreferences()
    public static let didChange = Notification.Name("RGFeaturePreferencesDidChange")
    public static let changedKeyUserInfoKey = "key"

    private static let knownSimpleSettingsKeys: Set<String> = Set(RGSimpleSettings.Keys.allCases.map(\.rawValue))

    private let cacheLock = NSLock()
    private var boolCache: [String: Bool?] = [:]
    private var stringCache: [String: String?] = [:]
    private var suppressExternalNotificationCount = 0
    private var defaultsObserver: NSObjectProtocol?

    private init() {
        self.defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.cacheLock.lock()
            let suppressed = self.suppressExternalNotificationCount > 0
            let trackedBoolKeys = Array(self.boolCache.keys)
            let trackedStringKeys = Array(self.stringCache.keys)
            self.cacheLock.unlock()

            let storage = UserDefaults.standard
            var refreshedBools: [String: Bool?] = [:]
            refreshedBools.reserveCapacity(trackedBoolKeys.count)
            for key in trackedBoolKeys {
                refreshedBools[key] = storage.object(forKey: key) as? Bool
            }
            var refreshedStrings: [String: String?] = [:]
            refreshedStrings.reserveCapacity(trackedStringKeys.count)
            for key in trackedStringKeys {
                refreshedStrings[key] = storage.string(forKey: key)
            }

            var changed = false
            self.cacheLock.lock()
            for (key, value) in refreshedBools {
                if let existing = self.boolCache[key], existing != value {
                    changed = true
                }
                self.boolCache[key] = .some(value)
            }
            for (key, value) in refreshedStrings {
                if let existing = self.stringCache[key], existing != value {
                    changed = true
                }
                self.stringCache[key] = .some(value)
            }
            self.cacheLock.unlock()

            if !suppressed && changed {
                // Never post synchronously inside UserDefaults.didChangeNotification: UIKit/TextKit
                // triggers -[NSUserDefaults registerDefaults:] mid-layout (e.g. inside ComponentHostView._update).
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    NotificationCenter.default.post(name: Self.didChange, object: self)
                }
            }
        }
    }

    deinit {
        if let observer = self.defaultsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func invalidateCache(notify: Bool = false) {
        self.cacheLock.lock()
        self.boolCache.removeAll(keepingCapacity: true)
        self.stringCache.removeAll(keepingCapacity: true)
        self.cacheLock.unlock()
        if notify {
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    public static func key(_ value: String) -> String {
        let suffix = value.hasPrefix("features.") ? String(value.dropFirst(9)) : value
        if Self.knownSimpleSettingsKeys.contains(suffix) { return suffix }
        return value.hasPrefix("features.") ? value : "features." + value
    }

    public func set(_ value: Any, forKey key: String) {
        let resolvedKey = Self.key(key)
        let storage = UserDefaults.standard
        let oldValue = Self.bool(resolvedKey, default: false)
        self.cacheLock.lock()
        self.suppressExternalNotificationCount += 1
        self.cacheLock.unlock()
        storage.set(value, forKey: resolvedKey)
        self.cacheLock.lock()
        self.suppressExternalNotificationCount -= 1
        if let boolValue = value as? Bool {
            self.boolCache[resolvedKey] = boolValue
            self.stringCache.removeValue(forKey: resolvedKey)
        } else if let stringValue = value as? String {
            self.stringCache[resolvedKey] = stringValue
            self.boolCache.removeValue(forKey: resolvedKey)
        } else {
            self.boolCache.removeValue(forKey: resolvedKey)
            self.stringCache.removeValue(forKey: resolvedKey)
        }
        self.cacheLock.unlock()
        if resolvedKey == "features.showFoldersInShareSheet" {
            NotificationCenter.default.post(name: RGSimpleSettings.shareSettingsDidChange, object: nil)
        }
        if resolvedKey == "features.enablePanguOnReceiving", oldValue != value as? Bool {
            NotificationCenter.default.post(name: RGSimpleSettings.featureMessagePresentationDidChange, object: nil)
        }
        NotificationCenter.default.post(name: Self.didChange, object: self, userInfo: [Self.changedKeyUserInfoKey: resolvedKey])
    }

    public func removeObject(forKey key: String) {
        let resolvedKey = Self.key(key)
        self.cacheLock.lock()
        self.suppressExternalNotificationCount += 1
        self.cacheLock.unlock()
        UserDefaults.standard.removeObject(forKey: resolvedKey)
        self.cacheLock.lock()
        self.suppressExternalNotificationCount -= 1
        self.boolCache[resolvedKey] = .some(nil)
        self.stringCache[resolvedKey] = .some(nil)
        self.cacheLock.unlock()
        if resolvedKey == "features.showFoldersInShareSheet" {
            NotificationCenter.default.post(name: RGSimpleSettings.shareSettingsDidChange, object: nil)
        }
        NotificationCenter.default.post(name: Self.didChange, object: self, userInfo: [Self.changedKeyUserInfoKey: resolvedKey])
    }

    public static func bool(_ key: String, default defaultValue: Bool = false) -> Bool {
        let resolvedKey = Self.key(key)
        let prefs = Self.shared
        prefs.cacheLock.lock()
        if let cached = prefs.boolCache[resolvedKey] {
            prefs.cacheLock.unlock()
            return cached ?? defaultValue
        }
        prefs.cacheLock.unlock()
        let stored = UserDefaults.standard.object(forKey: resolvedKey) as? Bool
        prefs.cacheLock.lock()
        prefs.boolCache[resolvedKey] = .some(stored)
        prefs.cacheLock.unlock()
        return stored ?? defaultValue
    }

    public static func string(_ key: String, default defaultValue: String) -> String {
        let resolvedKey = Self.key(key)
        let prefs = Self.shared
        prefs.cacheLock.lock()
        if let cached = prefs.stringCache[resolvedKey] {
            prefs.cacheLock.unlock()
            return cached ?? defaultValue
        }
        prefs.cacheLock.unlock()
        let stored = UserDefaults.standard.string(forKey: resolvedKey)
        prefs.cacheLock.lock()
        prefs.stringCache[resolvedKey] = .some(stored)
        prefs.cacheLock.unlock()
        return stored ?? defaultValue
    }
}

public enum RGFeatureChatListSwipeAction: String, CaseIterable {
    case both, folderSwitch = "switch", quickActions = "quick", none
    public var allowsFolderSwitch: Bool { self == .both || self == .folderSwitch }
    public var allowsQuickActions: Bool { self == .both || self == .quickActions }
}
public enum RGFeatureCommunityAvatarTapAction: String, CaseIterable { case chat, community, arrow }
public enum RGFeatureChatListStartupFolderMode: String, CaseIterable { case telegramDefault = "telegram", last, specific }
public enum RGFeatureChatListFolderTabDisplayMode: String, CaseIterable { case text, icon, iconAndText = "both" }
public enum RGFeatureGroupProfileSettingItem: String, CaseIterable, Hashable {
    case groupType, inviteLinks, linkedChannel, reactions, appearance, history, topics, location
    case members, permissions, admins, memberRequests, removedUsers, recentActions, community, deleteGroup, other
}

public extension RGSimpleSettings {
    static var featureMessagePresentationDidChange: Notification.Name { Notification.Name("RGFeatureMessagePresentationDidChange") }

    var showFoldersInShareSheet: Bool {
        get { RGFeaturePreferences.bool("features.showFoldersInShareSheet") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.showFoldersInShareSheet") }
    }
    var autoInlineBotEnabled: Bool {
        get { RGFeaturePreferences.bool("features.autoInlineBotEnabled") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.autoInlineBotEnabled") }
    }
    var hideSavedAndArchivedMessagesInList: Bool {
        get { RGFeaturePreferences.bool("features.hideSavedAndArchivedMessagesInList") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.hideSavedAndArchivedMessagesInList") }
    }
    var hidePrivateChatActivities: Bool {
        get { RGFeaturePreferences.bool("features.hidePrivateChatActivities") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.hidePrivateChatActivities") }
    }
    var tapMessageRowToOpenContextMenu: Bool {
        get { RGFeaturePreferences.bool("features.tapMessageRowToOpenContextMenu") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.tapMessageRowToOpenContextMenu") }
    }
    var confirmUnpin: Bool {
        get { RGFeaturePreferences.bool("features.confirmUnpin") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.confirmUnpin") }
    }
    var hideFolderUnreadCount: Bool {
        get { RGFeaturePreferences.bool("features.hideFolderUnreadCount") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.hideFolderUnreadCount") }
    }
    var showArchiveInFolders: Bool {
        get { RGFeaturePreferences.bool("features.showArchiveInFolders") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.showArchiveInFolders") }
    }
    var stayAtLatestMessageAfterRefresh: Bool {
        get { RGFeaturePreferences.bool("features.stayAtLatestMessageAfterRefresh") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.stayAtLatestMessageAfterRefresh") }
    }
    var enablePanguOnEditing: Bool {
        get { RGFeaturePreferences.bool("features.enablePanguOnEditing") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.enablePanguOnEditing") }
    }
    var enablePanguOnReceiving: Bool {
        get { RGFeaturePreferences.bool("features.enablePanguOnReceiving") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.enablePanguOnReceiving") }
    }
    var hideTopStories: Bool {
        get { RGFeaturePreferences.bool("features.hideTopStories") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.hideTopStories") }
    }
    var disableChatAvatarStories: Bool {
        get { RGFeaturePreferences.bool("features.disableChatAvatarStories") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.disableChatAvatarStories") }
    }
    var hideTabBarPermissionWarnings: Bool {
        get { RGFeaturePreferences.bool("features.hideTabBarPermissionWarnings") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.hideTabBarPermissionWarnings") }
    }
    var keepNewChatsVisibleAtTop: Bool {
        get { RGFeaturePreferences.bool("features.keepNewChatsVisibleAtTop") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.keepNewChatsVisibleAtTop") }
    }
    var chatListStartupFolderMode: String {
        get { RGFeaturePreferences.string("features.chatListStartupFolderMode", default: "telegram") }
        set {
            guard let mode = RGFeatureChatListStartupFolderMode(rawValue: newValue) else { return }
            rememberLastFolder = mode == .last
            RGFeaturePreferences.shared.set(mode.rawValue, forKey: "features.chatListStartupFolderMode")
        }
    }
    var chatListFolderTabDisplayMode: String {
        get { RGFeaturePreferences.string("features.chatListFolderTabDisplayMode", default: "text") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.chatListFolderTabDisplayMode") }
    }
    var communityAvatarTapAction: String {
        get { RGFeaturePreferences.string("features.communityAvatarTapAction", default: "community") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.communityAvatarTapAction") }
    }
    var videoPIPSwipeDirection: String {
        get { RGFeaturePreferences.string("features.videoPIPSwipeDirection", default: "up") }
        set { RGFeaturePreferences.shared.set(newValue, forKey: "features.videoPIPSwipeDirection") }
    }
    static var chatListAllChatsFolderId: Int32 { -1 }
    var chatListFolderTabsCompact: Bool { get { compactFolderNames } set { compactFolderNames = newValue } }
    var enablePanguOnSending: Bool { get { panguSpacing } set { panguSpacing = newValue } }
    var hideTabBarContacts: Bool { !bottomBarSettings.isVisible(.contacts) }
    var showTabBarSearch: Bool { bottomBarSettings.searchMode != .hidden }
    var chatListSwipeAction: String {
        get { RGFeaturePreferences.string("features.chatListSwipeAction", default: disableChatSwipeOptions ? "none" : "both") }
        set {
            disableChatSwipeOptions = newValue == "none"
            RGFeaturePreferences.shared.set(newValue, forKey: "features.chatListSwipeAction")
        }
    }
    var chatListSwipeActionMode: RGFeatureChatListSwipeAction { RGFeatureChatListSwipeAction(rawValue: chatListSwipeAction) ?? .both }
    var chatListStartupFolderModeValue: RGFeatureChatListStartupFolderMode {
        RGFeatureChatListStartupFolderMode(rawValue: RGFeaturePreferences.string("features.chatListStartupFolderMode", default: rememberLastFolder ? "last" : "telegram")) ?? .telegramDefault
    }
    var chatListFolderTabDisplayModeValue: RGFeatureChatListFolderTabDisplayMode { RGFeatureChatListFolderTabDisplayMode(rawValue: chatListFolderTabDisplayMode) ?? .text }
    var communityAvatarTapActionValue: RGFeatureCommunityAvatarTapAction { RGFeatureCommunityAvatarTapAction(rawValue: communityAvatarTapAction) ?? .community }
    var disableStoryCameraSwipeEffective: Bool { hideStories || disableSwipeToRecordStory }
    var disableChatAvatarStoriesEffective: Bool { hideStories || disableChatAvatarStories }
    func chatListStartupSpecificFolderId(accountPeerId: Int64) -> Int32? {
        let values = UserDefaults.standard.dictionary(forKey: "features.startupFolders") as? [String: String] ?? [:]
        return values[String(accountPeerId)].flatMap(Int32.init)
    }
    func setChatListStartupSpecificFolderId(_ value: Int32?, accountPeerId: Int64) {
        var values = UserDefaults.standard.dictionary(forKey: "features.startupFolders") as? [String: String] ?? [:]
        values[String(accountPeerId)] = value.map(String.init)
        RGFeaturePreferences.shared.set(values, forKey: "features.startupFolders")
    }
    func chatListStartupLastFolderId(accountPeerId: Int64) -> Int32? {
        lastAccountFolders[String(PeerIdCompat(accountPeerId))]
    }
    func setChatListStartupLastFolderId(_ value: Int32?, accountPeerId: Int64) {
        let key = String(PeerIdCompat(accountPeerId))
        if let value {
            lastAccountFolders[key] = value
        } else {
            lastAccountFolders.removeValue(forKey: key)
        }
    }
    func isGroupProfileSettingItemVisible(_ item: RGFeatureGroupProfileSettingItem) -> Bool {
        let value = RGFeaturePreferences.string("features.groupProfileSettingItems", default: "")
        return value.split(separator: ",").contains { $0 == item.rawValue }
    }
    func setGroupProfileSettingItemVisible(_ item: RGFeatureGroupProfileSettingItem, visible: Bool) {
        var items = Set(RGFeaturePreferences.string("features.groupProfileSettingItems", default: "").split(separator: ",").map(String.init))
        if visible { items.insert(item.rawValue) } else { items.remove(item.rawValue) }
        RGFeaturePreferences.shared.set(items.sorted().joined(separator: ","), forKey: "features.groupProfileSettingItems")
    }
}
// Telegram's legacy account-folder map used the unnamespaced account id.
private func PeerIdCompat(_ value: Int64) -> Int64 { value & 0x00ffffffffffffff }
