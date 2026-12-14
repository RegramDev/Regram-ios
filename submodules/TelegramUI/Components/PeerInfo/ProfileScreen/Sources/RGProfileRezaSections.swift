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

    // 1. Peer metadata card: ID, DC + region, creation date, registration date, mutual contact.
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

    if RGSimpleSettings.shared.showMutualContact, !snapshot.isMyProfile, peer.id != context.account.peerId,
       case let .user(user) = peer, user.botInfo == nil, !user.isDeleted, !user.flags.contains(.isSupport),
       user.flags.contains(.mutualContact) {
        infoRows.append(infoRow(id: "rg.mutualContact", label: i18n("Profile.MutualContact.Label", lang), value: i18n("Profile.MutualContact.Value", lang), onTap: { [weak controller] sourceView in
            guard let controller else { return }
            rgPresentMutualContactTooltip(context: context, controller: controller, sourceView: sourceView, presentationData: presentationData)
        }))
    }

    if !infoRows.isEmpty {
        sections.append(ProfileSectionStackView.Section(id: "rg.info", header: nil, rows: infoRows, footer: nil))
    }

    // 2. Consolidated first-level Reza Pro entry (remark, member controls, per-chat filters/ReSieve/recording, anti-revoke).
    let accountId = context.account.peerId.toInt64()
    if rgHasPeerProSettings(accountId: accountId, peer: peer, isMyProfile: snapshot.isMyProfile) {
        let id = "rg.pro"
        let isMyProfile = snapshot.isMyProfile
        tapActions[id] = { [weak controller] _ in
            guard let navigation = controller?.navigationController as? NavigationController else { return }
            navigation.pushViewController(rgPeerProSettingsController(context: context, peer: peer, isMyProfile: isMyProfile))
        }
        let summary = rgPeerProSettingsSummary(accountId: accountId, peer: peer, isMyProfile: isMyProfile, language: lang)
        let proRow = ProfileScreenComponent.disclosureRow(
            id: id,
            icon: nil,
            title: "Profile.RezaPro.Title".i18n(lang),
            value: summary.map { .text($0) } ?? .none,
            rowsContext: c,
            contents: &contents
        )
        sections.append(ProfileSectionStackView.Section(id: "rg.pro", header: nil, rows: [proRow], footer: nil))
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

// MARK: Regram — mutual contact tooltip on Profile v2.
func rgPresentMutualContactTooltip(context: AccountContext, controller: ViewController, sourceView: UIView, presentationData: PresentationData) {
    let language = presentationData.strings.rgLanguageCode
    let text = NSMutableAttributedString(string: "Profile.MutualContact.Value".i18n(language), attributes: [
        .font: Font.semibold(13.0),
        .foregroundColor: UIColor.white
    ])
    text.append(NSAttributedString(string: "\n\("Profile.MutualContact.Info".i18n(language))", attributes: [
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
