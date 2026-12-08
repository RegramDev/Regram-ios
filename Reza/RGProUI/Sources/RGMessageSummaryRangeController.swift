// MARK: Regram — time-bounded, cancellable paging in the current chat or topic, before any API upload.
import Foundation
import SwiftUI
import UIKit
import Display
import AccountContext
import TelegramCore
import Postbox
import SwiftSignalKit
import RGSwiftUI
import RGSimpleSettings
import RGStrings

private final class RGSummaryRangeLoader: ObservableObject {
    @Published var loading = false
    @Published var messages: [Message] = []
    @Published var errorKey: String?
    private let context: AccountContext
    private let peerId: PeerId
    private let threadId: Int64?
    private let isPeerCopyProtected: (() -> Signal<Bool, NoError>)?
    private let request = MetaDisposable()
    private var generation = UUID()
    init(context: AccountContext, peerId: PeerId, threadId: Int64?, isPeerCopyProtected: (() -> Signal<Bool, NoError>)? = nil) { self.context = context; self.peerId = peerId; self.threadId = threadId; self.isPeerCopyProtected = isPeerCopyProtected }
    deinit { request.dispose() }
    func cancel() { generation = UUID(); request.set(nil); loading = false }
    func load(from: Date, to: Date) {
        cancel(); messages = []; errorKey = nil
        guard RGSimpleSettings.shared.messageSummaryEnabled, from < to, to.timeIntervalSince1970 <= Double(Int32.max), from.timeIntervalSince1970 > 0 else { errorKey = "Summary.RangeInvalid"; return }
        let token = UUID(); generation = token; loading = true
        let lower = Int32(from.timeIntervalSince1970), upper = Int32(to.timeIntervalSince1970)
        let location = SearchMessagesLocation.peer(peerId: peerId, fromId: nil, tags: nil, reactions: nil, threadId: threadId, minDate: lower, maxDate: upper)
        var seen = Set<MessageId>(), accumulated: [Message] = [], bytes = 0, pages = 0
        func page(_ state: SearchMessagesState?) {
            guard self.generation == token else { return }
            self.request.set((self.context.engine.messages.searchMessages(location: location, query: "", state: state, limit: 100) |> take(1)
                |> map(Optional.init) |> timeout(25, queue: .mainQueue(), alternate: .single(nil)) |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self, self.generation == token else { return }
                guard let (result, next) = result else { self.loading = false; self.errorKey = "Summary.RangeFailed"; return }
                guard !result.rgRequestFailed else { self.loading = false; self.errorKey = "Summary.RangeFailed"; return }
                pages += 1
                for message in result.messages where message.timestamp >= lower && message.timestamp <= upper && seen.insert(message.id).inserted {
                    guard !message.rgTextContent.isEmpty,
                          !message.containsSecretMedia,
                          !message.isCopyProtected(),
                          !message.flags.contains(.CopyProtected),
                          !message.attributes.contains(where: { $0 is RGRevokedMessageAttribute || $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) else { continue }
                    bytes += message.rgTextContent.utf8.count + 10
                    accumulated.append(message)
                }
                guard bytes <= 64000, accumulated.count <= 5000, pages <= 100 else { self.loading = false; self.errorKey = "Summary.RangeTooLarge"; return }
                if result.completed {
                    self.messages = accumulated.sorted { $0.index < $1.index }; self.loading = false
                    if self.messages.isEmpty { self.errorKey = "Summary.RangeEmpty" }
                } else if state == next { self.loading = false; self.errorKey = "Summary.RangeFailed" }
                else { DispatchQueue.main.async { page(next) } }
            }))
        }
        if let isPeerCopyProtected = self.isPeerCopyProtected {
            self.request.set((isPeerCopyProtected() |> take(1) |> deliverOnMainQueue).start(next: { [weak self] isProtected in
                guard let self, self.generation == token else { return }
                if isProtected {
                    self.loading = false
                    self.errorKey = "Summary.RangeEmpty"
                } else {
                    page(nil)
                }
            }))
        } else {
            page(nil)
        }
    }
}
private struct RGSummaryRangeView: View {
    @Environment(\.lang) private var lang
    @Environment(\.rgSettingsColors) private var colors
    @ObservedObject var loader: RGSummaryRangeLoader
    let selectedMessages: [Message]
    let open: ([Message]) -> Void
    @State private var preset = "hour"
    @State private var start = Date().addingTimeInterval(-3600)
    @State private var end = Date()
    var body: some View {
        RGSettingsList {
            RGSettingsSection(footer: Text("Summary.RangeNotice".i18n(lang))) {
                Picker("Summary.Range".i18n(lang), selection: $preset) {
                    Text("Summary.LastHour".i18n(lang)).tag("hour")
                    Text("Summary.Today".i18n(lang)).tag("today")
                    Text("Summary.LastDay".i18n(lang)).tag("day")
                    Text("Summary.CustomRange".i18n(lang)).tag("custom")
                }.rgMenuPickerStyle().disabled(loader.loading)
                if preset == "custom" {
                    DatePicker("Summary.From".i18n(lang), selection: $start, in: ...Date()).disabled(loader.loading)
                    DatePicker("Summary.To".i18n(lang), selection: $end, in: ...Date()).disabled(loader.loading)
                }
                Button((loader.loading ? "Common.Cancel" : "Summary.LoadRange").i18n(lang)) {
                    if loader.loading { loader.cancel(); return }
                    let now = Date()
                    let from = preset == "today" ? Calendar.current.startOfDay(for: now) : preset == "day" ? now.addingTimeInterval(-86400) : preset == "custom" ? start : now.addingTimeInterval(-3600)
                    loader.load(from: from, to: preset == "custom" ? end : now)
                }
                if loader.loading { RGProgressView("Summary.LoadingRange".i18n(lang)) }
                if let key = loader.errorKey { Text(key.i18n(lang)).foregroundColor(colors.secondary) }
            }
            if !loader.messages.isEmpty {
                RGSettingsSection {
                    Text("Summary.Selected".i18n(lang) + " \(loader.messages.count)")
                    Button("Summary.ReviewRange".i18n(lang)) { open(loader.messages) }
                }
            }
            if !selectedMessages.isEmpty { RGSettingsSection { Button("Summary.OnlySelected".i18n(lang)) { open(selectedMessages) } } }
        }.environment(\.locale, Locale(identifier: lang)).onDisappear { loader.cancel() }
    }
}
public func rgMessageSummaryRangeController(context: AccountContext, peerId: PeerId, threadId: Int64?, selectedMessages: [Message] = []) -> ViewController? {
    guard RGSimpleSettings.shared.messageSummaryEnabled, peerId.namespace != Namespaces.Peer.SecretChat else { return nil }
    let data = context.sharedContext.currentPresentationData.with { $0 }
    let controller = LegacySwiftUIController(presentation: .navigation, theme: data.theme, strings: data.strings)
    controller.bindAppearance(context.sharedContext.presentationData); controller.title = "Summary.RangeAction".i18n(data.strings.rgLanguageCode)
    let isPeerCopyProtected: () -> Signal<Bool, NoError> = {
        context.account.postbox.transaction { transaction -> Bool in
            if let peer = transaction.getPeer(peerId) {
                if let channel = peer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
                    return true
                }
                if let group = peer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
                    return true
                }
            }
            if let cachedUserData = transaction.getPeerCachedData(peerId: peerId) as? CachedUserData,
               cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled) {
                return true
            }
            return false
        }
    }
    let loader = RGSummaryRangeLoader(context: context, peerId: peerId, threadId: threadId, isPeerCopyProtected: isPeerCopyProtected)
    let view = RGSwiftUIView(legacyController: controller, manageSafeArea: true) { RGSummaryRangeView(loader: loader, selectedMessages: selectedMessages, open: { [weak controller] messages in
        let _ = (isPeerCopyProtected() |> deliverOnMainQueue).startStandalone(next: { isProtected in
            guard !isProtected else {
                loader.errorKey = "Summary.ProtectedChat"
                return
            }
            guard let result = rgMessageSummaryController(context: context, messages: messages, permitsTimeRange: true) else { return }
            (controller?.navigationController as? NavigationController)?.pushViewController(result)
        })
    }) }
    controller.bind(controller: UIHostingController(rootView: view, ignoreSafeArea: true)); return controller
}
