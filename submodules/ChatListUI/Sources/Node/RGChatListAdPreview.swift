// MARK: Regram — apply the account's ad projection before text, emoji and thumbnails are rendered.
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext
import RGAdFilter // MARK: Regram

/// This stage changes display messages only. Ordering, drafts, unread state and the stored messages
/// stay intact. It runs after legacy keyword substitution and never sends read receipts.
final class RGChatListAdPreview {
    private struct PreviewSignature: Equatable {
        let id: EngineMessage.Id
        let groupingKey: Int64?
        let input: RGAdInput
        let mediaIds: [String]
    }
    private struct Recent {
        let top: [EngineMessage]
        let topSignatures: [PreviewSignature]
        let messages: [EngineMessage]
        var count: Int

        mutating func advance() {
            count = min(messages.count, count + 1)
            // Keep an album together so its caption can decide its otherwise empty attachments.
            while count > 0, count < messages.count, let key = messages[count - 1].groupingKey, messages[count].groupingKey == key { count += 1 }
        }
    }
    private static func previewSignature(_ message: EngineMessage) -> PreviewSignature {
        let raw = message._asMessage()
        return PreviewSignature(
            id: message.id,
            groupingKey: message.groupingKey,
            input: rgAdInput(raw),
            mediaIds: raw.media.map { String(describing: $0.id) }
        )
    }
    private static func previewSignatures(_ messages: [EngineMessage]) -> [PreviewSignature] {
        return messages.map(previewSignature)
    }
    private let context: AccountContext
    private let queue: Queue
    private let session: RGAdFilterSession
    private let scope = RGAdFilterSession.Scope.chatList(UUID())
    // Accessed on the view processing queue; raw originals allow corrections/settings to reproject.
    private var recent: [EnginePeer.Id: Recent] = [:]
    // Normal albums whose siblings are already confirmed visible, tracked by top message IDs in a
    // bounded cache so scrolling away and back neither refetches nor flashes blank.
    private var clearedAlbums: [EnginePeer.Id: [EngineMessage.Id]] = [:]
    // Last confirmed visible message per peer, used as an immediate stand-in while a newly arrived
    // hidden message fetches locally stored fallbacks from Postbox.
    private var lastVisibleMessages: [EnginePeer.Id: EngineMessage] = [:]
    private var lastFilterEpoch: UInt64 = 0

    init(context: AccountContext, queue: Queue) {
        self.context = context; self.queue = queue; self.session = RGAdFilterSession.get(context)
    }

    deinit { session.release(scope: scope) }

    func apply(to update: ChatListNodeViewUpdate) -> Signal<ChatListNodeViewUpdate, NoError> {
        let account = context.account.peerId
        let adEnabled = session.isEnabled
        let currentEpoch = session.currentEpoch
        if currentEpoch != lastFilterEpoch {
            lastFilterEpoch = currentEpoch
            recent.removeAll(keepingCapacity: false)
            clearedAlbums.removeAll(keepingCapacity: false)
            lastVisibleMessages.removeAll(keepingCapacity: false)
        }
        if !adEnabled && RGContentFilterState(accountPeerId: account).isEmpty {
            if !recent.isEmpty { recent.removeAll(keepingCapacity: false) }
            if !clearedAlbums.isEmpty { clearedAlbums.removeAll(keepingCapacity: false) }
            if !lastVisibleMessages.isEmpty { lastVisibleMessages.removeAll(keepingCapacity: false) }
            return .single(update)
        }
        let items = update.list.items + update.list.additionalItems.map(\.item)
        let visible = Set(items.compactMap { item -> EnginePeer.Id? in
            if case let .chatList(peerId) = item.id { return peerId }; return nil
        })
        recent = recent.filter { visible.contains($0.key) }
        if clearedAlbums.count > 1024 {
            clearedAlbums = clearedAlbums.filter { visible.contains($0.key) }
        }
        if lastVisibleMessages.count > 512 {
            lastVisibleMessages = lastVisibleMessages.filter { visible.contains($0.key) }
        }
        for item in items {
            if case let .chatList(peerId) = item.id {
                if let cached = recent[peerId], cached.topSignatures != Self.previewSignatures(item.messages) { recent.removeValue(forKey: peerId) }
                if let cleared = clearedAlbums[peerId], cleared != item.messages.map(\.id) { clearedAlbums.removeValue(forKey: peerId) }
            }
        }
        // A result for one row must not wait for all other rows. Each subscription owns
        // cancellable preparation/loading; the helper retains only this view's recent cache.
        return Signal { [self] subscriber in
            let work = PreviewWork(owner: self, update: update, emit: subscriber.putNext, complete: subscriber.putCompletion)
            work.advance()
            return ActionDisposable {
                if self.queue.isCurrent() { work.stop() }
                else { self.queue.async { work.stop() } }
            }
        } |> rgChatListPreviewUpdates()
    }

    private func sortedItems(_ update: ChatListNodeViewUpdate) -> [EngineChatList.Item] {
        return (update.list.items + update.list.additionalItems.map(\.item)).sorted { $0.index > $1.index }
    }

    private func sourceMessages(_ update: ChatListNodeViewUpdate, sortedItems items: [EngineChatList.Item]) -> [Message] {
        var sources: [Message] = [], seen = Set<MessageId>()
        func append(_ message: EngineMessage) {
            if seen.insert(message.id).inserted { sources.append(message._asMessage()) }
        }
        // Keep each row's next fallback beside its top message, so an earlier visible row
        // is not held behind unrelated/offscreen top messages. Stop at the first normal row.
        for item in items {
            for message in item.messages { append(message) }
            if case let .chatList(peerId) = item.id, let cached = recent[peerId], cached.topSignatures == Self.previewSignatures(item.messages) {
                for message in cached.messages.prefix(cached.count) { append(message) }
            }
        }
        for group in update.list.groupItems { if let message = group.topMessage { append(message) } }
        return sources
    }

    /// Advance only past confirmed hidden candidates; unknown/model-unavailable rows are
    /// never certified as normal and never start a busy retry loop.
    private func nextMissing(_ items: [EngineChatList.Item], adEnabled: Bool, hidden: Set<MessageId>, keywords: RGContentFilterState) -> [EnginePeer.Id: [EngineMessage]] {
        let account = context.account.peerId
        func visible(_ message: EngineMessage) -> Bool {
            !hidden.contains(message.id) && (keywords.isEmpty || !keywords.shouldHide(message: message))
        }
        for item in items {
            guard case let .chatList(peerId) = item.id, var cached = recent[peerId] else { continue }
            if item.messages.allSatisfy({ !visible($0) }) {
                while cached.count < cached.messages.count,
                      cached.messages.prefix(cached.count).allSatisfy({ !visible($0) }) {
                    cached.advance()
                }
                recent[peerId] = cached
            } else if adEnabled, let groupingKey = item.messages.first?.groupingKey {
                // Evict non-hidden normal albums once every album sibling has been prepared so they
                // cannot exhaust the 128-chat recent cache cap.
                let albumSiblings = cached.messages.filter { $0.groupingKey == groupingKey }
                if albumSiblings.allSatisfy({ session.isPrepared($0._asMessage(), accountPeerId: account, scope: scope) }) && item.messages.allSatisfy({ !hidden.contains($0.id) }) {
                    recent.removeValue(forKey: peerId)
                    clearedAlbums[peerId] = item.messages.map(\.id)
                }
            }
        }
        var missing: [EnginePeer.Id: [EngineMessage]] = [:]
        for item in items {
            guard case let .chatList(peerId) = item.id, !item.messages.isEmpty, recent[peerId] == nil else { continue }
            let needsAlbumLookup = adEnabled
                && clearedAlbums[peerId] != item.messages.map(\.id)
                && item.messages.contains(where: { $0.groupingKey != nil && session.canPrepare($0._asMessage(), accountPeerId: account) })
            // A captionless album top may require the caption carried by another local message when ad filtering is active.
            if item.messages.allSatisfy({ hidden.contains($0.id) }) || needsAlbumLookup {
                if missing.count < min(16, max(0, 128 - recent.count)) { missing[peerId] = item.messages }
            }
        }
        return missing
    }

    /// Runs on the list processing queue. Progress is coalesced locally instead of posting
    /// a global settings refresh for every newly confirmed normal message.
    private final class PreviewWork {
        let owner: RGChatListAdPreview
        let update: ChatListNodeViewUpdate
        let emit: (ChatListNodeViewUpdate) -> Void
        let complete: () -> Void
        let history = MetaDisposable()
        var request: RGAdWorkRequest?
        var requestedIds: [MessageId]?
        var requestedSignatures: [MessageId: PreviewSignature] = [:]
        var generation = 0
        var preparing = false
        var fetching = false
        var scheduled = false
        var stopped = false

        init(owner: RGChatListAdPreview, update: ChatListNodeViewUpdate, emit: @escaping (ChatListNodeViewUpdate) -> Void, complete: @escaping () -> Void) {
            self.owner = owner; self.update = update; self.emit = emit; self.complete = complete
        }

        func stop() {
            stopped = true; generation += 1
            request?.cancel(); request = nil; history.dispose()
        }

        func progressed() {
            guard !stopped, !scheduled else { return }
            scheduled = true
            owner.queue.after(0.016) { [weak self] in
                guard let self else { return }
                self.scheduled = false; self.advance()
            }
        }

        func advance() {
            guard !stopped else { return }
            let account = owner.context.account.peerId
            let adEnabled = owner.session.isEnabled
            let keywords = RGContentFilterState(accountPeerId: account)
            if !adEnabled && keywords.isEmpty {
                emit(update)
                stopped = true
                complete()
                return
            }
            let sorted = owner.sortedItems(update)
            var messages = owner.sourceMessages(update, sortedItems: sorted)
            if adEnabled {
                // MARK: Regram — resolve cached semantic verdicts and fast deterministic rules
                // before the first preview frame renders to avoid raw -> trimmed flicker.
                owner.session.prepareReadySync(messages, accountPeerId: account, scope: owner.scope, budget: 0.015)
            }
            let hidden = adEnabled ? owner.session.hiddenMessageIds(in: messages, accountPeerId: account, scope: owner.scope) : []
            let missing = owner.nextMissing(sorted, adEnabled: adEnabled, hidden: hidden, keywords: keywords)
            emit(owner.project(update, account: account, hidden: hidden, keywords: keywords))
            if !fetching, !missing.isEmpty {
                fetching = true
                history.set((owner.context.engine.messages.locallyStoredRecentMessages(peerIds: Array(missing.keys), limit: 50)
                |> deliverOn(owner.queue)).start(next: { [weak self] messages in
                    guard let self, !self.stopped else { return }
                    self.fetching = false
                    for (peerId, top) in missing {
                        guard let newest = top.map(\.index).max() else { continue }
                        var cached = Recent(top: top, topSignatures: RGChatListAdPreview.previewSignatures(top), messages: (messages[peerId] ?? []).filter { $0.index <= newest }, count: 0)
                        cached.advance(); self.owner.recent[peerId] = cached
                    }
                    self.advance()
                }))
            }
            if adEnabled {
                messages = owner.sourceMessages(update, sortedItems: sorted)
                let ids = messages.map(\.id)
                let signatures = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, RGChatListAdPreview.previewSignature(EngineMessage($0))) })
                if !messages.isEmpty, (requestedIds != ids || requestedSignatures != signatures) {
                    requestedIds = ids; requestedSignatures = signatures
                    generation += 1
                    let current = generation
                    preparing = true
                    let previous = request
                    request = owner.session.prepareProgressively(messages, accountPeerId: account, scope: owner.scope, progress: { [weak self] _ in
                        guard let self else { return }
                        self.owner.queue.async { [weak self] in
                            guard let self, current == self.generation else { return }
                            self.progressed()
                        }
                    }, completion: { [weak self] in
                        guard let self else { return }
                        self.owner.queue.async { [weak self] in
                            guard let self, !self.stopped, current == self.generation else { return }
                            self.preparing = false; self.advance()
                        }
                    })
                    previous?.cancel()
                }
            }
            if !preparing && !fetching {
                stopped = true
                complete()
            }
        }

        deinit {
            request?.cancel()
            history.dispose()
        }
    }

    private func project(_ update: ChatListNodeViewUpdate, account: EnginePeer.Id, hidden: Set<MessageId>, keywords: RGContentFilterState) -> ChatListNodeViewUpdate {
        let adEnabled = session.isEnabled
        func visibleFallback(_ message: EngineMessage) -> Bool {
            !hidden.contains(message.id) && (keywords.isEmpty || !keywords.shouldHide(message: message))
        }
        func display(_ message: EngineMessage) -> EngineMessage {
            EngineMessage(session.display(message._asMessage(), accountPeerId: account, scope: scope))
        }
        func isCaptionlessAdAlbumPending(_ item: EngineChatList.Item, peerId: EnginePeer.Id, signatures: [PreviewSignature]) -> Bool {
            guard adEnabled,
                  let groupingKey = item.messages.first?.groupingKey,
                  item.messages.allSatisfy({ $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0._asMessage().attributes.contains(where: { $0 is ReplyMarkupMessageAttribute }) }),
                  item.messages.contains(where: { session.canPrepare($0._asMessage(), accountPeerId: account) }) else {
                return false
            }
            if clearedAlbums[peerId] == item.messages.map(\.id) { return false }
            // MARK: Regram — do not blank normal captionless albums before sibling lookup finishes;
            // only hide once loaded siblings contain a caption that is hidden or still under review.
            guard let cached = recent[peerId], cached.topSignatures == signatures else { return false }
            let captionSiblings = cached.messages.filter {
                $0.groupingKey == groupingKey && (!$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0._asMessage().attributes.contains(where: { $0 is ReplyMarkupMessageAttribute }))
            }
            guard !captionSiblings.isEmpty else { return false }
            return captionSiblings.contains { hidden.contains($0.id) || !session.isPrepared($0._asMessage(), accountPeerId: account, scope: scope) }
        }
        func item(_ item: EngineChatList.Item) -> EngineChatList.Item {
            // Do not blank keyword-only rows that RGChatListPreviewSubstitution intentionally kept while loading;
            // only remove ad-hidden top messages here, and enforce both filters on fallback candidates.
            var messages: [EngineMessage]
            let topSignatures: [PreviewSignature]
            if case let .chatList(peerId) = item.id {
                topSignatures = Self.previewSignatures(item.messages)
                if isCaptionlessAdAlbumPending(item, peerId: peerId, signatures: topSignatures) {
                    messages = []
                } else {
                    messages = item.messages.filter { !hidden.contains($0.id) }.map(display)
                }
                if messages.isEmpty, !item.messages.isEmpty {
                    if let cached = recent[peerId], cached.topSignatures == topSignatures,
                       let fallback = cached.messages.prefix(cached.count).first(where: { session.isPrepared($0._asMessage(), accountPeerId: account, scope: scope) && visibleFallback($0) }) {
                        messages = [display(fallback)]
                        lastVisibleMessages[peerId] = fallback
                    } else if recent[peerId] == nil,
                              let newestTop = item.messages.map(\.index).max(),
                              let previousVisible = lastVisibleMessages[peerId],
                              previousVisible.index < newestTop,
                              session.isPrepared(previousVisible._asMessage(), accountPeerId: account, scope: scope),
                              visibleFallback(previousVisible) {
                        messages = [display(previousVisible)]
                    }
                } else if let firstVisible = item.messages.first(where: { !hidden.contains($0.id) && session.isPrepared($0._asMessage(), accountPeerId: account, scope: scope) && visibleFallback($0) }) {
                    lastVisibleMessages[peerId] = firstVisible
                }
            } else {
                messages = item.messages.filter { !hidden.contains($0.id) }.map(display)
            }
            guard messages != item.messages else { return item }
            return EngineChatList.Item(
                id: item.id, index: item.index, messages: messages, readCounters: item.readCounters,
                isMuted: item.isMuted, draft: item.draft, threadData: item.threadData,
                renderedPeer: item.renderedPeer, presence: item.presence,
                hasUnseenMentions: item.hasUnseenMentions, hasUnseenReactions: item.hasUnseenReactions,
                hasUnseenPollVotes: item.hasUnseenPollVotes, forumTopicData: item.forumTopicData,
                topForumTopicItems: item.topForumTopicItems, hasFailed: item.hasFailed,
                isContact: item.isContact, autoremoveTimeout: item.autoremoveTimeout,
                storyStats: item.storyStats, displayAsTopicList: item.displayAsTopicList,
                isPremiumRequiredToMessage: item.isPremiumRequiredToMessage,
                mediaDraftContentType: item.mediaDraftContentType,
                isSpam: item.isSpam
            )
        }
        let items = update.list.items.map(item)
        let additional = update.list.additionalItems.map { EngineChatList.AdditionalItem(item: item($0.item), promoInfo: $0.promoInfo) }
        let groups = update.list.groupItems.map { group -> EngineChatList.GroupItem in
            let message = group.topMessage.flatMap { visibleFallback($0) ? display($0) : nil }
            return EngineChatList.GroupItem(id: group.id, topMessage: message, items: group.items, unreadCount: group.unreadCount)
        }
        guard items != update.list.items || additional != update.list.additionalItems || groups != update.list.groupItems else { return update }
        return ChatListNodeViewUpdate(list: EngineChatList(items: items, groupItems: groups, additionalItems: additional,
            hasEarlier: update.list.hasEarlier, hasLater: update.list.hasLater, isLoading: update.list.isLoading), type: update.type, scrollPosition: update.scrollPosition)
    }
}
