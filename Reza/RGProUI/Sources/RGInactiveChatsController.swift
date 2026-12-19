// MARK: Regram — inspect and batch-leave long-inactive groups and channels.
import Foundation
import SwiftUI
import UIKit
import RGSwiftUI
import RGStrings
import AccountContext
import Display
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramPresentationData
import UndoUI

private enum RGInactiveThreshold: Int, CaseIterable, Identifiable {
    case days30 = 30
    case days90 = 90
    case days180 = 180
    case days365 = 365

    var id: Int { self.rawValue }

    var localizationKey: String {
        return "InactiveChats.Threshold.\(self.rawValue)"
    }
}

private enum RGInactiveFilterType: String, CaseIterable, Identifiable {
    case all
    case groups
    case channels

    var id: String { self.rawValue }

    var localizationKey: String {
        switch self {
        case .all: return "InactiveChats.Filter.All"
        case .groups: return "InactiveChats.Filter.Groups"
        case .channels: return "InactiveChats.Filter.Channels"
        }
    }
}

private final class RGInactiveChatsModel: ObservableObject {
    @Published var allCandidates: [RGInactiveChatCandidate] = []
    @Published var selectedIds: Set<EnginePeer.Id> = []
    @Published var threshold: RGInactiveThreshold = .days90 {
        didSet { self.pruneSelection() }
    }
    @Published var filterType: RGInactiveFilterType = .all {
        didSet { self.pruneSelection() }
    }
    @Published var includeArchived: Bool = true {
        didSet { self.scan() }
    }
    @Published var query: String = ""
    @Published var hasListHoles: Bool = false
    @Published var scanning: Bool = false
    @Published var verifying: Bool = false
    @Published var leaving: Bool = false
    @Published var statusNote: String? = nil

    private let context: AccountContext
    private let scanDisposable = MetaDisposable()
    private let verifyDisposable = MetaDisposable()
    private let leaveDisposable = MetaDisposable()
    private var scanGeneration = UUID()

    init(context: AccountContext) {
        self.context = context
    }

    deinit {
        self.scanDisposable.dispose()
        self.verifyDisposable.dispose()
        self.leaveDisposable.dispose()
    }

    var isBusy: Bool {
        return self.scanning || self.verifying || self.leaving
    }

    var filteredCandidates: [RGInactiveChatCandidate] {
        let now = Int32(Date().timeIntervalSince1970)
        let cutoff = now - Int32(self.threshold.rawValue) * 86_400
        let trimmedQuery = self.query.trimmingCharacters(in: .whitespacesAndNewlines)

        return self.allCandidates.filter { candidate in
            switch self.filterType {
            case .all:
                break
            case .groups:
                if candidate.isChannel { return false }
            case .channels:
                if !candidate.isChannel { return false }
            }

            if candidate.lastMessageTimestamp > 0 && candidate.lastMessageTimestamp > cutoff {
                return false
            }

            if !trimmedQuery.isEmpty {
                let titleMatch = candidate.title.localizedCaseInsensitiveContains(trimmedQuery)
                let usernameMatch = candidate.username?.localizedCaseInsensitiveContains(trimmedQuery) ?? false
                if !titleMatch && !usernameMatch {
                    return false
                }
            }
            return true
        }
    }

    var selectedCandidates: [RGInactiveChatCandidate] {
        return self.filteredCandidates.filter { self.selectedIds.contains($0.peerId) }
    }

    var verifiedCount: Int {
        return self.filteredCandidates.filter(\.serverVerified).count
    }

    func scan() {
        self.verifyDisposable.set(nil)
        self.verifying = false
        self.scanning = true
        self.statusNote = nil
        let generation = UUID()
        self.scanGeneration = generation
        let includeArchived = self.includeArchived

        self.scanDisposable.set((rgScanLocalInactiveChats(account: self.context.account, includeArchived: includeArchived)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.scanGeneration == generation else { return }
            self.allCandidates = result.candidates
            self.hasListHoles = result.hasListHoles
            self.scanning = false
            self.pruneSelection()
        }))
    }

    func verifyFilteredOnServer(lang: String) {
        let targets = self.filteredCandidates.map(\.peerId)
        guard !targets.isEmpty, !self.isBusy else { return }
        self.verifying = true
        self.statusNote = nil
        let generation = self.scanGeneration
        let beforeCount = targets.count

        self.verifyDisposable.set((rgVerifyInactiveChatsOnServer(account: self.context.account, peerIds: targets)
        |> deliverOnMainQueue).start(next: { [weak self] serverMap in
            guard let self, self.scanGeneration == generation else { return }
            var updated: [RGInactiveChatCandidate] = []
            updated.reserveCapacity(self.allCandidates.count)
            for var candidate in self.allCandidates {
                if let info = serverMap[candidate.peerId] {
                    if !info.stillMember {
                        continue
                    }
                    if info.lastMessageTimestamp > 0 {
                        candidate.lastMessageTimestamp = max(candidate.lastMessageTimestamp, info.lastMessageTimestamp)
                        candidate.hasNoLocalMessages = false
                    } else if info.isEmptyDialog {
                        candidate.hasNoLocalMessages = true
                    }
                    candidate.unreadCount = info.unreadCount
                    candidate.serverVerified = true
                }
                updated.append(candidate)
            }
            updated.sort { lhs, rhs in
                if lhs.lastMessageTimestamp != rhs.lastMessageTimestamp {
                    return lhs.lastMessageTimestamp < rhs.lastMessageTimestamp
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            self.allCandidates = updated
            self.verifying = false
            self.pruneSelection()
            let afterCount = self.filteredCandidates.count
            let activeFound = max(0, beforeCount - afterCount)
            self.statusNote = "InactiveChats.VerifiedSummary".i18n(lang, args: String(serverMap.count), String(activeFound))
        }))
    }

    func toggle(_ peerId: EnginePeer.Id) {
        if self.selectedIds.contains(peerId) {
            self.selectedIds.remove(peerId)
        } else {
            self.selectedIds.insert(peerId)
        }
    }

    func selectSafeFiltered() {
        let safeIds = self.filteredCandidates.filter(\.isSafeToAutoSelect).map(\.peerId)
        self.selectedIds = Set(safeIds)
    }

    func clearSelection() {
        self.selectedIds.removeAll()
    }

    func leaveSelected(completion: @escaping (Int, Int) -> Void) {
        let ids = self.selectedCandidates.map(\.peerId)
        guard !ids.isEmpty, !self.isBusy else { return }
        self.leaving = true
        let idSet = Set(ids)

        self.leaveDisposable.set((rgLeaveInactiveChats(account: self.context.account, peerIds: ids)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            self.leaving = false
            self.allCandidates.removeAll { idSet.contains($0.peerId) }
            self.selectedIds.subtract(idSet)
            completion(result.left, result.failed)
        }))
    }

    private func pruneSelection() {
        let visible = Set(self.filteredCandidates.map(\.peerId))
        self.selectedIds = self.selectedIds.intersection(visible)
    }
}

private enum RGInactiveDateFormatter {
    static let shortDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private struct RGInactiveBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(self.text)
            .font(.caption2.weight(.medium))
            .foregroundColor(self.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(self.color.opacity(0.14))
            .clipShape(Capsule())
    }
}

private struct RGInactiveChatsView: View {
    @Environment(\.lang) private var lang
    @Environment(\.rgPresentationTheme) private var theme
    @ObservedObject var model: RGInactiveChatsModel
    let openChat: (EnginePeer) -> Void
    let confirmLeave: ([RGInactiveChatCandidate], @escaping () -> Void) -> Void
    let notifyResult: (Int, Int) -> Void

    private var accentColor: Color {
        Color(uiColor: self.theme?.list.itemAccentColor ?? .systemBlue)
    }

    private var secondaryColor: Color {
        Color(uiColor: self.theme?.list.itemSecondaryTextColor ?? .secondaryLabel)
    }

    private var filtered: [RGInactiveChatCandidate] {
        self.model.filteredCandidates
    }

    var body: some View {
        RGSettingsList {
            RGSettingsSection(footer: Text("InactiveChats.Notice".i18n(self.lang)).foregroundColor(self.secondaryColor)) {
                Picker("InactiveChats.Threshold".i18n(self.lang), selection: self.$model.threshold) {
                    ForEach(RGInactiveThreshold.allCases) { item in
                        Text(item.localizationKey.i18n(self.lang)).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .disabled(self.model.isBusy)

                Picker("InactiveChats.Filter".i18n(self.lang), selection: self.$model.filterType) {
                    ForEach(RGInactiveFilterType.allCases) { item in
                        Text(item.localizationKey.i18n(self.lang)).tag(item)
                    }
                }
                .pickerStyle(.menu)
                .disabled(self.model.isBusy)

                Toggle("InactiveChats.IncludeArchived".i18n(self.lang), isOn: self.$model.includeArchived)
                    .disabled(self.model.isBusy)

                TextField("InactiveChats.Search".i18n(self.lang), text: self.$model.query)
            }

            RGSettingsSection {
                HStack {
                    Text("InactiveChats.Summary".i18n(self.lang, args: String(self.filtered.count), String(self.model.allCandidates.count)))
                        .font(.footnote)
                        .foregroundColor(self.secondaryColor)
                    Spacer()
                    if self.model.isBusy {
                        ProgressView()
                    }
                }

                if self.model.hasListHoles {
                    Text("InactiveChats.HolesNotice".i18n(self.lang))
                        .font(.footnote)
                        .foregroundColor(.orange)
                }

                if let note = self.model.statusNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundColor(self.accentColor)
                }

                Button("InactiveChats.VerifyServer".i18n(self.lang)) {
                    self.model.verifyFilteredOnServer(lang: self.lang)
                }
                .disabled(self.model.isBusy || self.filtered.isEmpty)

                Button("InactiveChats.Rescan".i18n(self.lang)) {
                    self.model.scan()
                }
                .disabled(self.model.isBusy)

                if !self.filtered.isEmpty {
                    Button("InactiveChats.SelectSafe".i18n(self.lang)) {
                        self.model.selectSafeFiltered()
                    }
                    .disabled(self.model.isBusy)
                }

                if !self.model.selectedIds.isEmpty {
                    Button("InactiveChats.ClearSelection".i18n(self.lang)) {
                        self.model.clearSelection()
                    }
                    .disabled(self.model.isBusy)

                    Button("InactiveChats.LeaveSelected".i18n(self.lang, args: String(self.model.selectedCandidates.count)), role: .destructive) {
                        let chosen = self.model.selectedCandidates
                        self.confirmLeave(chosen) {
                            self.model.leaveSelected { left, failed in
                                self.notifyResult(left, failed)
                            }
                        }
                    }
                    .disabled(self.model.isBusy)
                }
            }

            RGSettingsSection {
                if self.model.scanning && self.model.allCandidates.isEmpty {
                    HStack {
                        ProgressView()
                        Text("InactiveChats.Scanning".i18n(self.lang))
                            .foregroundColor(self.secondaryColor)
                    }
                } else if self.filtered.isEmpty {
                    Text("InactiveChats.Empty".i18n(self.lang))
                        .foregroundColor(self.secondaryColor)
                } else {
                    ForEach(self.filtered) { candidate in
                        self.row(for: candidate)
                    }
                }
            }
        }
        .onAppear {
            if self.model.allCandidates.isEmpty && !self.model.scanning {
                self.model.scan()
            }
        }
    }

    @ViewBuilder
    private func row(for candidate: RGInactiveChatCandidate) -> some View {
        let selected = self.model.selectedIds.contains(candidate.peerId)
        HStack(spacing: 12) {
            Button {
                self.model.toggle(candidate.peerId)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21))
                        .foregroundColor(selected ? self.accentColor : self.secondaryColor)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(candidate.title)
                            .lineLimit(2)
                            .rgPrimaryText()

                        if let username = candidate.username, !username.isEmpty {
                            Text("@\(username)")
                                .font(.caption)
                                .foregroundColor(self.secondaryColor)
                        }

                        Text(self.activityLine(for: candidate))
                            .font(.caption)
                            .foregroundColor(self.secondaryColor)

                        self.badgesRow(for: candidate)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(self.model.leaving)

            Button {
                self.openChat(candidate.peer)
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 18))
                    .foregroundColor(self.accentColor)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("InactiveChats.Inspect".i18n(self.lang)))
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func badgesRow(for candidate: RGInactiveChatCandidate) -> some View {
        let hasAnyBadge = candidate.isCreator || candidate.isAdmin || candidate.isPinned || candidate.unreadCount > 0 || candidate.isArchived || candidate.serverVerified || (candidate.hasNoLocalMessages && !candidate.serverVerified)
        if hasAnyBadge {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    if candidate.isCreator {
                        RGInactiveBadge(text: "InactiveChats.Risk.Creator".i18n(self.lang), color: .red)
                    } else if candidate.isAdmin {
                        RGInactiveBadge(text: "InactiveChats.Risk.Admin".i18n(self.lang), color: .orange)
                    }
                    if candidate.isPinned {
                        RGInactiveBadge(text: "InactiveChats.Risk.Pinned".i18n(self.lang), color: .blue)
                    }
                    if candidate.unreadCount > 0 {
                        RGInactiveBadge(text: "InactiveChats.Risk.Unread".i18n(self.lang, args: String(candidate.unreadCount)), color: .blue)
                    }
                    if candidate.isArchived {
                        RGInactiveBadge(text: "InactiveChats.Tag.Archived".i18n(self.lang), color: .gray)
                    }
                    if candidate.serverVerified {
                        RGInactiveBadge(text: "InactiveChats.Tag.Verified".i18n(self.lang), color: .green)
                    } else if candidate.hasNoLocalMessages {
                        RGInactiveBadge(text: "InactiveChats.Tag.NoLocalHistory".i18n(self.lang), color: .orange)
                    }
                }
            }
        }
    }

    private func activityLine(for candidate: RGInactiveChatCandidate) -> String {
        let kindKey: String
        if candidate.isChannel {
            kindKey = "InactiveChats.Kind.Channel"
        } else if candidate.isSupergroup {
            kindKey = "InactiveChats.Kind.Supergroup"
        } else {
            kindKey = "InactiveChats.Kind.Group"
        }
        let kind = kindKey.i18n(self.lang)
        guard candidate.lastMessageTimestamp > 0 else {
            return "\(kind) · " + "InactiveChats.NoActivityDate".i18n(self.lang)
        }
        let now = Int32(Date().timeIntervalSince1970)
        let days = max(0, Int((now - candidate.lastMessageTimestamp) / 86_400))
        let dateText = RGInactiveDateFormatter.shortDate.string(from: Date(timeIntervalSince1970: TimeInterval(candidate.lastMessageTimestamp)))
        return "\(kind) · " + "InactiveChats.DaysAgo".i18n(self.lang, args: String(days), dateText)
    }
}

public func rgInactiveChatsController(context: AccountContext, focusSetting: String? = nil) -> ViewController {
    let data = context.sharedContext.currentPresentationData.with { $0 }
    let controller = LegacySwiftUIController(presentation: .navigation, theme: data.theme, strings: data.strings)
    controller.bindAppearance(context.sharedContext.presentationData)
    controller.title = "InactiveChats.Title".i18n(data.strings.rgLanguageCode)
    let model = RGInactiveChatsModel(context: context)

    let content = RGSwiftUIView(legacyController: controller, manageSafeArea: true, content: {
        RGInactiveChatsView(
            model: model,
            openChat: { [weak controller] peer in
                guard let navigation = controller?.navigationController as? NavigationController else { return }
                context.sharedContext.navigateToChatController(
                    NavigateToChatControllerParams(
                        navigationController: navigation,
                        context: context,
                        chatLocation: .peer(peer)
                    )
                )
            },
            confirmLeave: { [weak controller] selected, apply in
                guard let controller else { return }
                let current = context.sharedContext.currentPresentationData.with { $0 }
                let lang = current.strings.rgLanguageCode
                let riskyCount = selected.filter { !$0.isSafeToAutoSelect }.count
                let unverifiedCount = selected.filter { !$0.serverVerified }.count
                var notice = "InactiveChats.ConfirmMessage".i18n(lang, args: String(selected.count))
                if riskyCount > 0 {
                    notice += "\n" + "InactiveChats.ConfirmRiskWarning".i18n(lang, args: String(riskyCount))
                }
                if unverifiedCount > 0 {
                    notice += "\n" + "InactiveChats.ConfirmUnverifiedWarning".i18n(lang, args: String(unverifiedCount))
                }
                let sheet = ActionSheetController(presentationData: current)
                sheet.setItemGroups([
                    ActionSheetItemGroup(items: [
                        ActionSheetTextItem(title: notice),
                        ActionSheetButtonItem(title: "InactiveChats.ConfirmAction".i18n(lang, args: String(selected.count)), color: .destructive, action: { [weak sheet] in
                            sheet?.dismissAnimated()
                            apply()
                        })
                    ]),
                    ActionSheetItemGroup(items: [
                        ActionSheetButtonItem(title: current.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                            sheet?.dismissAnimated()
                        })
                    ])
                ])
                controller.present(sheet, in: .window(.root))
            },
            notifyResult: { [weak controller] left, failed in
                guard let controller else { return }
                let current = context.sharedContext.currentPresentationData.with { $0 }
                let lang = current.strings.rgLanguageCode
                let text: String
                if failed > 0 {
                    text = "InactiveChats.DonePartial".i18n(lang, args: String(left), String(failed))
                } else {
                    text = "InactiveChats.Done".i18n(lang, args: String(left))
                }
                controller.present(okUndoController(text, current), in: .window(.root))
            }
        )
    })
    controller.bind(controller: UIHostingController(rootView: content.rgSettingsPage("inactiveChats", focus: focusSetting), ignoreSafeArea: true))
    return controller
}
