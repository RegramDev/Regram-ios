// MARK: Regram — consolidated per-chat Reza Pro settings pushed from a single Profile disclosure row.
import Foundation
import UIKit
import AccountContext
import Display
import ItemListUI
import LocalizedPeerData
import RGSimpleSettings
import RGStrings
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

public func rgHasPeerProSettings(accountId: Int64, peer: EnginePeer, isMyProfile: Bool) -> Bool {
    if peer.rgCanSetGroupRemark {
        return true
    }
    switch peer {
    case .legacyGroup:
        return true
    case let .channel(channel):
        if case .group = channel.info { return true }
    default:
        break
    }
    return !isMyProfile && peer.id.toInt64() != accountId
}

public func rgPeerProSettingsSummary(accountId: Int64, peer: EnginePeer, isMyProfile: Bool, language: String) -> String? {
    let peerId = peer.id.toInt64()
    if peer.rgCanSetGroupRemark, let remark = RGGroupRemarks.shared.name(accountId: accountId, peerId: peerId), !remark.isEmpty {
        return remark
    }
    var customizedCount = 0
    let isGroup: Bool
    let isAdFilteringPeer: Bool
    switch peer {
    case .legacyGroup:
        isGroup = true
        isAdFilteringPeer = true
    case let .channel(channel):
        if case .group = channel.info { isGroup = true } else { isGroup = false }
        isAdFilteringPeer = true
    default:
        isGroup = false
        isAdFilteringPeer = false
    }
    if isGroup {
        if !RGSimpleSettings.shared.groupHiddenSenders.senderIds(accountId: accountId, groupId: peerId).isEmpty {
            customizedCount += 1
        }
        if !RGSimpleSettings.shared.groupNotificationSenders.senderIds(accountId: accountId, groupId: peerId).isEmpty {
            customizedCount += 1
        }
    }
    if !isMyProfile && peerId != accountId {
        if case let .user(user) = peer, !user.isDeleted && !user.flags.contains(.isSupport),
           RGSimpleSettings.shared.isPeerBlocked(peerId) {
            customizedCount += 1
        }
        if !RGSimpleSettings.shared.isMessageFilterEnabled(forPeer: peerId) {
            customizedCount += 1
        }
        if isAdFilteringPeer {
            let prefs = RGSimpleSettings.shared.chatPreferences(accountId: accountId, peerId: peerId)
            if prefs.adFiltering == false { customizedCount += 1 }
            if prefs.adRecording == false { customizedCount += 1 }
        }
        if RGSimpleSettings.shared.isAntiRevokeEnabled(forPeer: peerId) != RGSimpleSettings.shared.antiRevoke {
            customizedCount += 1
        }
    }
    guard customizedCount > 0 else { return nil }
    return "Profile.RezaPro.SummaryCount".i18n(language, args: "\(customizedCount)")
}

private final class RGPeerProSettingsArguments {
    let openRemark: () -> Void
    let openGroupMembers: (RGGroupMemberSettingsMode) -> Void
    let toggleHideSender: (Bool) -> Void
    let toggleExemptChat: (Bool) -> Void
    let toggleMessageFilter: (Bool) -> Void
    let toggleAdFilter: (Bool) -> Void
    let toggleAdRecording: (Bool) -> Void
    let openAdRecords: () -> Void
    let toggleAntiRevoke: (Bool) -> Void

    init(
        openRemark: @escaping () -> Void,
        openGroupMembers: @escaping (RGGroupMemberSettingsMode) -> Void,
        toggleHideSender: @escaping (Bool) -> Void,
        toggleExemptChat: @escaping (Bool) -> Void,
        toggleMessageFilter: @escaping (Bool) -> Void,
        toggleAdFilter: @escaping (Bool) -> Void,
        toggleAdRecording: @escaping (Bool) -> Void,
        openAdRecords: @escaping () -> Void,
        toggleAntiRevoke: @escaping (Bool) -> Void
    ) {
        self.openRemark = openRemark
        self.openGroupMembers = openGroupMembers
        self.toggleHideSender = toggleHideSender
        self.toggleExemptChat = toggleExemptChat
        self.toggleMessageFilter = toggleMessageFilter
        self.toggleAdFilter = toggleAdFilter
        self.toggleAdRecording = toggleAdRecording
        self.openAdRecords = openAdRecords
        self.toggleAntiRevoke = toggleAntiRevoke
    }
}

private enum RGPeerProSettingsSection: ItemListSectionId {
    case localTools = 0
    case hideSender = 1
    case filters = 2
    case antiRevoke = 3
}

private enum RGPeerProSettingsEntryId: Int32, Hashable {
    case remark = 0
    case groupHidden = 1
    case groupReminders = 2
    case hideSender = 10
    case hideSenderFooter = 11
    case exemptChat = 20
    case messageFilter = 21
    case adFilter = 22
    case adRecording = 23
    case adRecords = 24
    case filtersFooter = 25
    case antiRevoke = 30
    case antiRevokeFooter = 31
}

private enum RGPeerProSettingsEntry: ItemListNodeEntry {
    case remark(String, String)
    case groupHidden(String, String)
    case groupReminders(String, String)
    case hideSender(String, Bool)
    case hideSenderFooter(String)
    case exemptChat(String, Bool)
    case messageFilter(String, Bool)
    case adFilter(String, Bool)
    case adRecording(String, Bool, Bool)
    case adRecords(String)
    case filtersFooter(String)
    case antiRevoke(String, Bool)
    case antiRevokeFooter(String)

    var section: ItemListSectionId {
        switch self {
        case .remark, .groupHidden, .groupReminders:
            return RGPeerProSettingsSection.localTools.rawValue
        case .hideSender, .hideSenderFooter:
            return RGPeerProSettingsSection.hideSender.rawValue
        case .exemptChat, .messageFilter, .adFilter, .adRecording, .adRecords, .filtersFooter:
            return RGPeerProSettingsSection.filters.rawValue
        case .antiRevoke, .antiRevokeFooter:
            return RGPeerProSettingsSection.antiRevoke.rawValue
        }
    }

    var stableId: RGPeerProSettingsEntryId {
        switch self {
        case .remark: return .remark
        case .groupHidden: return .groupHidden
        case .groupReminders: return .groupReminders
        case .hideSender: return .hideSender
        case .hideSenderFooter: return .hideSenderFooter
        case .exemptChat: return .exemptChat
        case .messageFilter: return .messageFilter
        case .adFilter: return .adFilter
        case .adRecording: return .adRecording
        case .adRecords: return .adRecords
        case .filtersFooter: return .filtersFooter
        case .antiRevoke: return .antiRevoke
        case .antiRevokeFooter: return .antiRevokeFooter
        }
    }

    static func <(lhs: RGPeerProSettingsEntry, rhs: RGPeerProSettingsEntry) -> Bool {
        return lhs.stableId.rawValue < rhs.stableId.rawValue
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! RGPeerProSettingsArguments
        switch self {
        case let .remark(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: arguments.openRemark)
        case let .groupHidden(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.openGroupMembers(.hidden)
            })
        case let .groupReminders(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.openGroupMembers(.reminders)
            })
        case let .hideSender(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: arguments.toggleHideSender)
        case let .hideSenderFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .exemptChat(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: arguments.toggleExemptChat)
        case let .messageFilter(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: arguments.toggleMessageFilter)
        case let .adFilter(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: arguments.toggleAdFilter)
        case let .adRecording(title, value, enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, enabled: enabled, sectionId: self.section, style: .blocks, updated: arguments.toggleAdRecording)
        case let .adRecords(title):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: "", sectionId: self.section, style: .blocks, action: arguments.openAdRecords)
        case let .filtersFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .antiRevoke(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: arguments.toggleAntiRevoke)
        case let .antiRevokeFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

public func rgPeerProSettingsController(context: AccountContext, peer: EnginePeer, isMyProfile: Bool) -> ViewController {
    let accountId = context.account.peerId.toInt64()
    let peerId = peer.id.toInt64()
    let refreshPromise = ValuePromise<Int32>(0, ignoreRepeated: false)
    var refreshRevision: Int32 = 0
    let bump: () -> Void = {
        refreshRevision &+= 1
        refreshPromise.set(refreshRevision)
    }

    var pushController: ((ViewController) -> Void)?

    let isGroup: Bool
    let isAdFilteringPeer: Bool
    switch peer {
    case .legacyGroup:
        isGroup = true
        isAdFilteringPeer = true
    case let .channel(channel):
        if case .group = channel.info { isGroup = true } else { isGroup = false }
        isAdFilteringPeer = true
    default:
        isGroup = false
        isAdFilteringPeer = false
    }

    let arguments = RGPeerProSettingsArguments(
        openRemark: {
            pushController?(rgGroupRemarkController(context: context, peer: peer))
        },
        openGroupMembers: { mode in
            pushController?(rgGroupMemberSettingsController(context: context, groupId: peer.id, mode: mode))
        },
        toggleHideSender: { value in
            RGSimpleSettings.shared.setPeerBlocked(peerId, blocked: value)
            bump()
        },
        toggleExemptChat: { exempt in
            RGSimpleSettings.shared.setMessageFilterEnabled(!exempt, forPeer: peerId)
            var prefs = RGSimpleSettings.shared.chatPreferences(accountId: accountId, peerId: peerId)
            if exempt {
                prefs.adFiltering = false
                prefs.adRecording = false
            } else {
                prefs.adFiltering = nil
                prefs.adRecording = nil
            }
            RGSimpleSettings.shared.setChatPreferences(prefs, accountId: accountId, peerId: peerId)
            bump()
        },
        toggleMessageFilter: { value in
            RGSimpleSettings.shared.setMessageFilterEnabled(value, forPeer: peerId)
            bump()
        },
        toggleAdFilter: { value in
            var prefs = RGSimpleSettings.shared.chatPreferences(accountId: accountId, peerId: peerId)
            prefs.adFiltering = value ? nil : false
            RGSimpleSettings.shared.setChatPreferences(prefs, accountId: accountId, peerId: peerId)
            bump()
        },
        toggleAdRecording: { value in
            var prefs = RGSimpleSettings.shared.chatPreferences(accountId: accountId, peerId: peerId)
            prefs.adRecording = value ? nil : false
            RGSimpleSettings.shared.setChatPreferences(prefs, accountId: accountId, peerId: peerId)
            bump()
        },
        openAdRecords: {
            pushController?(context.sharedContext.makeRGAdRecordsController(context: context, peerId: peer.id))
        },
        toggleAntiRevoke: { value in
            RGSimpleSettings.shared.setAntiRevokeEnabled(value, forPeer: peerId)
            bump()
        }
    )

    let externalUpdates = Signal<Int32, NoError> { subscriber in
        var token: Int32 = 0
        subscriber.putNext(token)
        let emit: () -> Void = {
            token &+= 1
            subscriber.putNext(token)
        }
        let remarkObserver = NotificationCenter.default.addObserver(forName: RGGroupRemarks.didChange, object: nil, queue: .main) { notification in
            guard let change = notification.object as? RGGroupRemarkChange,
                  change.accountId == accountId, change.peerId == peerId else { return }
            emit()
        }
        let filterObserver = NotificationCenter.default.addObserver(forName: RGSimpleSettings.contentFiltersDidChangeNotification, object: nil, queue: .main) { _ in
            emit()
        }
        let revokeObserver = NotificationCenter.default.addObserver(forName: RGSimpleSettings.revokedMarkerDidChange, object: nil, queue: .main) { _ in
            emit()
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(remarkObserver)
            NotificationCenter.default.removeObserver(filterObserver)
            NotificationCenter.default.removeObserver(revokeObserver)
        }
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        refreshPromise.get(),
        externalUpdates
    )
    |> map { presentationData, _, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let lang = presentationData.strings.rgLanguageCode
        var entries: [RGPeerProSettingsEntry] = []

        if peer.rgCanSetGroupRemark {
            let remark = RGGroupRemarks.shared.name(accountId: accountId, peerId: peerId)
            entries.append(.remark("\(peer.rgRemarkLocalizationPrefix).Title".i18n(lang), remark ?? "GroupRemark.NotSet".i18n(lang)))
        }

        if isGroup {
            let hiddenCount = RGSimpleSettings.shared.groupHiddenSenders.senderIds(accountId: accountId, groupId: peerId).count
            entries.append(.groupHidden("GroupMembers.Hidden.Title".i18n(lang), hiddenCount == 0 ? "" : "\(hiddenCount)"))
            let reminderCount = RGSimpleSettings.shared.groupNotificationSenders.senderIds(accountId: accountId, groupId: peerId).count
            entries.append(.groupReminders("GroupMembers.Reminders.Title".i18n(lang), reminderCount == 0 ? "" : "\(reminderCount)"))
        }

        if !isMyProfile && peerId != accountId {
            if case let .user(user) = peer, !user.isDeleted && !user.flags.contains(.isSupport) {
                entries.append(.hideSender("BlockUser.Block".i18n(lang), RGSimpleSettings.shared.isPeerBlocked(peerId)))
                entries.append(.hideSenderFooter("BlockUser.Notice".i18n(lang)))
            }

            let keywordEnabled = RGSimpleSettings.shared.isMessageFilterEnabled(forPeer: peerId)
            if isAdFilteringPeer {
                let prefs = RGSimpleSettings.shared.chatPreferences(accountId: accountId, peerId: peerId)
                let adEnabled = prefs.adFiltering != false
                let recordingEnabled = prefs.adRecording != false
                let isExempt = !keywordEnabled && !adEnabled && !recordingEnabled
                entries.append(.exemptChat("Profile.RezaPro.ExemptChat".i18n(lang), isExempt))
                entries.append(.messageFilter("MessageFilter.PerChat.Title".i18n(lang), keywordEnabled))
                entries.append(.adFilter("AdSamples.PerChat.Title".i18n(lang), adEnabled))
                entries.append(.adRecording("AdSamples.PerChat.Recording".i18n(lang), recordingEnabled, adEnabled))
                entries.append(.adRecords("AdSamples.PerChat.Records".i18n(lang)))
                entries.append(.filtersFooter("AdSamples.PerChat.RecordingNotice".i18n(lang)))
            } else {
                entries.append(.messageFilter("MessageFilter.PerChat.Title".i18n(lang), keywordEnabled))
                entries.append(.filtersFooter("MessageFilter.PerChat.Notice".i18n(lang)))
            }

            entries.append(.antiRevoke("AntiRevoke.PerChat.Title".i18n(lang), RGSimpleSettings.shared.isAntiRevokeEnabled(forPeer: peerId)))
            let antiRevokeFooterKey = RGSimpleSettings.shared.antiRevoke ? "AntiRevoke.PerChat.AllChatsNotice" : "AntiRevoke.PerChat.Notice"
            entries.append(.antiRevokeFooter(antiRevokeFooterKey.i18n(lang)))
        }

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text("Profile.RezaPro.Title".i18n(lang)),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back)
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            animateChanges: false
        )
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .default
    pushController = { [weak controller] next in
        (controller?.navigationController as? NavigationController)?.pushViewController(next)
    }
    controller.didAppear = { firstTime in
        guard !firstTime else { return }
        bump()
    }
    return controller
}
