// MARK: Regram — Reza profile cards (ID, DC, dates, remarks, member controls, per-chat filters & anti-revoke) for Profile v2.
import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import PeerInfoData
import ProfileModel
import LocalizedPeerData
import UndoUI
import RGSimpleSettings
import RGStrings
import RGSettingsUI
import RGRegDateScheme
import RGProfileBadge
import TooltipUI

struct RGProfileRezaSectionsResult {
    var sections: [ProfileSectionStackView.Section]
    var tapActions: [String: (UIView) -> Void]
}

private func rgEmojiFlag(for countryCode: String) -> String {
    guard countryCode.count == 2 else { return "" }
    let base: UInt32 = 127397
    var scalarView = String.UnicodeScalarView()
    for scalar in countryCode.uppercased().unicodeScalars {
        guard scalar.value >= 65 && scalar.value <= 90, let flagScalar = UnicodeScalar(base + scalar.value) else {
            return ""
        }
        scalarView.append(flagScalar)
    }
    return String(scalarView)
}

func rgBuildProfileRezaSections(
    data: PeerInfoScreenData?,
    snapshot: ProfileSnapshot,
    context: AccountContext,
    presentationData: PresentationData,
    rowsContext c: ProfileBotRowsContext,
    contents: inout [String: ProfileInfoRowCustomContent],
    controller: ProfileScreen?
) -> RGProfileRezaSectionsResult {
    guard let data, let peer = data.peer, !snapshot.isMediaOnly else {
        return RGProfileRezaSectionsResult(sections: [], tapActions: [:])
    }

    let strings = presentationData.strings
    let lang = strings.rgLanguageCode
    let font = Font.regular(c.fontSize)
    var sections: [ProfileSectionStackView.Section] = []
    var tapActions: [String: (UIView) -> Void] = [:]

    func copyToPasteboard(_ text: String) {
        UIPasteboard.general.string = text
        let currentPresentation = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(
            UndoOverlayController(
                presentationData: currentPresentation,
                content: .copy(text: currentPresentation.strings.Conversation_TextCopied),
                elevatedLayout: false,
                animateInAsReplacement: false,
                action: { _ in return false }
            ),
            in: .current
        )
    }

    func infoRow(id: String, label: String, value: String, onTap: @escaping (UIView) -> Void) -> ProfileInfoCardView.Row {
        tapActions[id] = onTap
        let attrValue = NSAttributedString(string: value, font: font, textColor: ProfileInfoCardView.textSentinels.value)
        return ProfileInfoCardView.Row(
            id: id,
            label: label,
            value: attrValue,
            hasTap: true,
            hasMenu: false,
            accessibilityLabel: label.isEmpty ? value : "\(label), \(value)"
        )
    }

    func switchRow(id: String, title: String, icon: UIImage? = nil, value: Bool, onToggle: @escaping (Bool) -> Void) -> ProfileInfoCardView.Row {
        let content = (contents[id] as? ProfileSwitchRowContent) ?? ProfileSwitchRowContent()
        contents[id] = content
        content.state = ProfileSwitchRowContent.State(
            icon: icon,
            title: title,
            isOn: value,
            titleColor: c.colors.value,
            frameColor: c.theme.list.itemSwitchColors.frameColor,
            contentColor: c.theme.list.itemSwitchColors.contentColor,
            accessibilityOn: strings.VoiceOver_Common_On,
            accessibilityOff: strings.VoiceOver_Common_Off,
            accessibilityHint: strings.VoiceOver_Common_SwitchHint
        )
        content.onToggle = onToggle
        return ProfileInfoCardView.Row(
            id: id,
            label: "",
            value: NSAttributedString(),
            hasTap: false,
            hasMenu: false,
            accessibilityLabel: title,
            custom: content
        )
    }

    // 1. Peer metadata card: ID, DC + region, creation date, registration date.
    var infoRows: [ProfileInfoCardView.Row] = []
    let idText: String
    switch peer {
    case let .user(user):
        idText = String(user.id.id._internalGetInt64Value())
    case let .legacyGroup(group):
        idText = String(group.id.id._internalGetInt64Value())
    case let .channel(channel):
        idText = "-100" + String(channel.id.id._internalGetInt64Value())
    case let .secretChat(secretChat):
        idText = String(secretChat.id.id._internalGetInt64Value())
    case let .community(community):
        idText = String(community.id.id._internalGetInt64Value())
    }

    if RGSimpleSettings.shared.showProfileId {
        infoRows.append(infoRow(id: "rg.id", label: "ID", value: idText, onTap: { _ in
            copyToPasteboard(idText)
        }))
    }

    if RGSimpleSettings.shared.showDC {
        var dcId: Int? = nil
        var phoneCountryText = ""
        if let cachedData = data.cachedData as? CachedUserData, let phoneCountry = cachedData.peerStatusSettings?.phoneCountry {
            var countryName = ""
            let countriesConfiguration = context.currentCountriesConfiguration.with { $0 }
            if let country = countriesConfiguration.countries.first(where: { $0.id == phoneCountry }) {
                countryName = country.localizedName ?? country.name
            } else if phoneCountry == "FT" {
                countryName = strings.Chat_NonContactUser_AnonymousNumber
            } else if phoneCountry == "TS" {
                countryName = "Test"
            }
            let flag = rgEmojiFlag(for: phoneCountry)
            phoneCountryText = flag.isEmpty ? countryName : "\(flag) \(countryName)"
        }
        if let smallProfileImage = peer.smallProfileImage, let cloudResource = smallProfileImage.resource as? CloudPeerPhotoSizeMediaResource {
            dcId = cloudResource.datacenterId
        }
        let dcValue: String
        let dcLabel: String
        if let dcId {
            let title = RGDatacenterLocation.title(dcId)
            if phoneCountryText.isEmpty {
                dcLabel = "DC"
                dcValue = title
            } else {
                dcLabel = title
                dcValue = phoneCountryText
            }
        } else if !phoneCountryText.isEmpty {
            dcLabel = "DC"
            dcValue = phoneCountryText
        } else {
            dcLabel = ""
            dcValue = ""
        }
        if !dcValue.isEmpty {
            infoRows.append(infoRow(id: "rg.dc", label: dcLabel, value: dcValue, onTap: { _ in
                copyToPasteboard(dcLabel == "DC" ? dcValue : "\(dcLabel) · \(dcValue)")
            }))
        }
    }

    if RGSimpleSettings.shared.showCreationDate, let channelCreationTimestamp = data.channelCreationTimestamp {
        let creationDateString = stringForDate(timestamp: channelCreationTimestamp, strings: strings)
        let rawTemplate = i18n("Chat.Created", lang, "")
        let createdLabel = rawTemplate.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":：")))
        infoRows.append(infoRow(id: "rg.created", label: createdLabel.isEmpty ? "Created" : createdLabel, value: creationDateString, onTap: { _ in
            copyToPasteboard(creationDateString)
        }))
    }

    // MARK: Regram — show group join date when opening a member profile from a group/supergroup chat.
    if let nearest = controller?.rgNearestChatParticipant, let invitedAt = nearest.1 {
        let joinedDateString = stringForDate(timestamp: invitedAt, strings: strings)
        let joinedLabel = i18n("Chat.JoinedDateTitle", lang, nearest.0 ?? "chat")
        infoRows.append(infoRow(id: "rg.joinedDate", label: joinedLabel, value: joinedDateString, onTap: { _ in
            copyToPasteboard(joinedDateString)
        }))
    }

    if RGSimpleSettings.shared.showRegDate {
        var regDateString = ""
        if let cachedData = data.cachedData as? CachedUserData, let registrationDate = cachedData.peerStatusSettings?.registrationDate {
            let components = registrationDate.components(separatedBy: ".")
            if components.count == 2, let first = Int32(components[0]), let second = Int32(components[1]) {
                regDateString = stringForMonth(strings: strings, month: first - 1, ofYear: second - 1900)
            }
        }
        if let regDate = data.regDate, regDateString.isEmpty {
            let regTimestamp = Int32((regDate.from + regDate.to) / 2)
            let estimatedDate = Date(timeIntervalSince1970: Double(regTimestamp))
            let windowIsWide = (regDate.to - regDate.from) > 400 * 86_400
            switch context.currentAppConfiguration.with({ $0 }).rgWebSettings.global.regdateFormat {
            case "year":
                regDateString = stringForDateWithoutDayAndMonth(date: estimatedDate, strings: strings)
            default:
                if windowIsWide {
                    regDateString = stringForDateWithoutDayAndMonth(date: estimatedDate, strings: strings)
                } else {
                    regDateString = stringForDateWithoutDay(date: estimatedDate, strings: strings)
                }
            }
            regDateString = "~\(regDateString)"
        }
        if !regDateString.isEmpty {
            infoRows.append(infoRow(id: "rg.regDate", label: i18n("Chat.RegDate", lang), value: regDateString, onTap: { _ in
                copyToPasteboard(regDateString)
            }))
        }
    }

    if !infoRows.isEmpty {
        sections.append(ProfileSectionStackView.Section(id: "rg.info", header: nil, rows: infoRows, footer: nil))
    }

    // 2. Group / Channel local tools: local remark & scoped group member controls.
    var groupRows: [ProfileInfoCardView.Row] = []
    if peer.rgCanSetGroupRemark {
        let remark = RGGroupRemarks.shared.name(accountId: context.account.peerId.toInt64(), peerId: peer.id.toInt64())
        let id = "rg.remark"
        tapActions[id] = { [weak controller] _ in
            guard let navigation = controller?.navigationController as? NavigationController else { return }
            navigation.pushViewController(rgGroupRemarkController(context: context, peer: peer))
        }
        groupRows.append(ProfileScreenComponent.disclosureRow(
            id: id,
            icon: nil,
            title: "\(peer.rgRemarkLocalizationPrefix).Title".i18n(lang),
            value: .text(remark ?? "GroupRemark.NotSet".i18n(lang)),
            rowsContext: c,
            contents: &contents
        ))
    }

    let isGroup: Bool
    switch peer {
    case .legacyGroup:
        isGroup = true
    case let .channel(channel):
        if case .group = channel.info { isGroup = true } else { isGroup = false }
    default:
        isGroup = false
    }
    if isGroup {
        let accountId = context.account.peerId.toInt64()
        for mode in [RGGroupMemberSettingsMode.hidden, .reminders] {
            let id = mode == .hidden ? "rg.groupHidden" : "rg.groupReminders"
            let selection = mode == .hidden ? RGSimpleSettings.shared.groupHiddenSenders : RGSimpleSettings.shared.groupNotificationSenders
            let count = selection.senderIds(accountId: accountId, groupId: peer.id.toInt64()).count
            tapActions[id] = { [weak controller] _ in
                guard let navigation = controller?.navigationController as? NavigationController else { return }
                navigation.pushViewController(rgGroupMemberSettingsController(context: context, groupId: peer.id, mode: mode))
            }
            groupRows.append(ProfileScreenComponent.disclosureRow(
                id: id,
                icon: nil,
                title: (mode == .hidden ? "GroupMembers.Hidden.Title" : "GroupMembers.Reminders.Title").i18n(lang),
                value: count == 0 ? .none : .text("\(count)"),
                rowsContext: c,
                contents: &contents
            ))
        }
    }

    if !groupRows.isEmpty {
        sections.append(ProfileSectionStackView.Section(id: "rg.groupTools", header: nil, rows: groupRows, footer: nil))
    }

    // 3. Per-chat Reza switches (skip on My Profile / Saved Messages).
    if !snapshot.isMyProfile && peer.id != context.account.peerId {
        let peerIdInt64 = peer.id.toInt64()

        // Client-side hide sender messages (for users and bots).
        if case let .user(user) = peer, !user.isDeleted && !user.flags.contains(.isSupport) {
            let hideRow = switchRow(
                id: "rg.hideSender",
                title: "BlockUser.Block".i18n(lang),
                icon: PresentationResourcesSettings.block,
                value: RGSimpleSettings.shared.isPeerBlocked(peerIdInt64),
                onToggle: { value in
                    RGSimpleSettings.shared.setPeerBlocked(peerIdInt64, blocked: value)
                }
            )
            let footer = ProfileScreenComponent.botCommentText("BlockUser.Notice".i18n(lang), rowsContext: c)
            sections.append(ProfileSectionStackView.Section(id: "rg.hideSender", header: nil, rows: [hideRow], footer: footer))
        }

        // Per-chat Message Filter + ReSieve Ad Filter & Records.
        var filterRows: [ProfileInfoCardView.Row] = []
        filterRows.append(switchRow(
            id: "rg.messageFilter",
            title: "MessageFilter.PerChat.Title".i18n(lang),
            value: RGSimpleSettings.shared.isMessageFilterEnabled(forPeer: peerIdInt64),
            onToggle: { value in
                RGSimpleSettings.shared.setMessageFilterEnabled(value, forPeer: peerIdInt64)
            }
        ))

        let isAdFilteringPeer: Bool
        switch peer {
        case .channel, .legacyGroup:
            isAdFilteringPeer = true
        default:
            isAdFilteringPeer = false
        }

        let filterFooterText: String
        if isAdFilteringPeer {
            let accountId = context.account.peerId.toInt64()
            let preferences = RGSimpleSettings.shared.chatPreferences(accountId: accountId, peerId: peerIdInt64)
            filterRows.append(switchRow(
                id: "rg.adFilter",
                title: "AdSamples.PerChat.Title".i18n(lang),
                value: preferences.adFiltering != false,
                onToggle: { value in
                    var updated = RGSimpleSettings.shared.chatPreferences(accountId: accountId, peerId: peerIdInt64)
                    updated.adFiltering = value ? nil : false
                    RGSimpleSettings.shared.setChatPreferences(updated, accountId: accountId, peerId: peerIdInt64)
                }
            ))
            let recordsId = "rg.adRecords"
            tapActions[recordsId] = { [weak controller] _ in
                guard let navigation = controller?.navigationController as? NavigationController else { return }
                navigation.pushViewController(context.sharedContext.makeRGAdRecordsController(context: context, peerId: peer.id))
            }
            filterRows.append(ProfileScreenComponent.disclosureRow(
                id: recordsId,
                icon: nil,
                title: "AdSamples.PerChat.Records".i18n(lang),
                value: .none,
                rowsContext: c,
                contents: &contents
            ))
            filterFooterText = "AdSamples.PerChat.Notice".i18n(lang)
        } else {
            filterFooterText = "MessageFilter.PerChat.Notice".i18n(lang)
        }
        sections.append(ProfileSectionStackView.Section(
            id: "rg.messageFilters",
            header: nil,
            rows: filterRows,
            footer: ProfileScreenComponent.botCommentText(filterFooterText, rowsContext: c)
        ))

        // Per-chat Anti-Revoke (always offered so users can individually disable even when global anti-revoke is ON).
        let antiRevokeRow = switchRow(
            id: "rg.antiRevoke",
            title: "AntiRevoke.PerChat.Title".i18n(lang),
            value: RGSimpleSettings.shared.isAntiRevokeEnabled(forPeer: peerIdInt64),
            onToggle: { value in
                RGSimpleSettings.shared.setAntiRevokeEnabled(value, forPeer: peerIdInt64)
            }
        )
        let antiRevokeFooterKey = RGSimpleSettings.shared.antiRevoke ? "AntiRevoke.PerChat.AllChatsNotice" : "AntiRevoke.PerChat.Notice"
        sections.append(ProfileSectionStackView.Section(
            id: "rg.antiRevoke",
            header: nil,
            rows: [antiRevokeRow],
            footer: ProfileScreenComponent.botCommentText(antiRevokeFooterKey.i18n(lang), rowsContext: c)
        ))
    }

    return RGProfileRezaSectionsResult(sections: sections, tapActions: tapActions)
}

// MARK: Regram — map ProfileEditRow to user-selectable Group Profile management items.
func rgGroupProfileSettingItem(for row: ProfileEditRow) -> RGFeatureGroupProfileSettingItem? {
    switch row {
    case .groupType:
        return .groupType
    case .groupChatHistory:
        return .history
    case .groupInviteLinks:
        return .inviteLinks
    case .groupLinkedChannel:
        return .linkedChannel
    case .groupReactions:
        return .reactions
    case .groupAppearance:
        return .appearance
    case .groupTopics:
        return .topics
    case .groupMembers:
        return .members
    case .groupPermissions:
        return .permissions
    case .groupAdmins:
        return .admins
    case .groupMemberRequests:
        return .memberRequests
    case .groupRemovedUsers:
        return .removedUsers
    case .groupRecentActions:
        return .recentActions
    case .groupCommunity, .groupAddToCommunity, .groupRemoveFromCommunity:
        return .community
    case .deleteGroup:
        return .deleteGroup
    case .groupWelcomeMessages:
        return .other
    default:
        return nil
    }
}

// MARK: Regram — role badge tooltip shared by Profile v2 and Settings v2.
func rgPresentProfileBadgeTooltip(context: AccountContext, controller: ViewController, sourceView: UIView, badge: RGProfileBadge, presentationData: PresentationData) {
    let language = presentationData.strings.rgLanguageCode
    let text = NSMutableAttributedString(string: badge.title(language: language), attributes: [
        .font: Font.semibold(13.0),
        .foregroundColor: UIColor.white
    ])
    text.append(NSAttributedString(string: "\n\(badge.info(language: language))", attributes: [
        .font: Font.regular(13.0),
        .foregroundColor: UIColor.white.withAlphaComponent(0.86)
    ]))
    let sourceRect = sourceView.convert(sourceView.bounds, to: controller.view)
    controller.present(TooltipScreen(
        context: context,
        account: context.account,
        sharedContext: context.sharedContext,
        text: .attributedString(text: text),
        style: .customBlur(UIColor(rgb: 0x000000, alpha: 0.65), -4.0),
        arrowStyle: .small,
        location: .point(sourceRect, .bottom),
        isShimmering: true,
        cornerRadius: 10.0,
        shouldDismissOnTouch: { _, _ in .dismiss(consume: false) }
    ), in: .current)
}
