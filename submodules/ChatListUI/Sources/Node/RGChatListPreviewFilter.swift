import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import AccountContext

// MARK: Regram
// A chat list item carries only the top message of its conversation, so when that message is hidden
// by the message filter or by a hidden sender the row would be left previewing something the user
// asked not to see. This walks back through locally stored history to find the newest message that
// is still visible and previews that instead.
//
// A hidden message should leave no other trace in the list either, so a substituted row is also
// ordered by the message it now previews, and a conversation whose only unread messages are hidden
// ones is marked read (see `markReadIfOnlyHiddenUnread`).

/// How far back to look for a visible message before giving up on a conversation. A chat where the
/// last N messages are all hidden simply shows no preview, which is the honest result.
private let rgPreviewLookbackLimit = 50

/// Upper bound on conversations looked up in a single pass. A broad filter rule can match the top
/// message of a great many chats at once, and each lookup is a history scan on the Postbox queue —
/// the same queue that opening a conversation needs. Capping keeps a wide rule from starving it;
/// beyond the cap the rows keep their original preview until a later pass picks them up.
private let rgPreviewLookupBatchLimit = 16

final class RGChatListPreviewSubstitution {
    private struct CacheEntry {
        /// The top message the lookup was performed for; a new top message invalidates the entry.
        let topMessageId: EngineMessage.Id
        let filterGeneration: Int
        let replacement: EngineMessage?
    }

    private let context: AccountContext
    /// Where the looked-up history is matched. The lookup's transaction completes on the Postbox
    /// queue, which history loads for an open chat also wait on.
    private let queue: Queue
    /// Top messages change rarely, so caching by (peer, top message) makes the steady-state cost of
    /// this whole feature zero: no transaction runs unless something actually moved.
    private let cache = Atomic<[EnginePeer.Id: CacheEntry]>(value: [:])
    /// The newest top message each conversation was last seen with that was *not* hidden. A hidden
    /// message arriving on top of it leaves that as the newest visible one, so it can stand in at
    /// once while the lookup confirms it. Without it the row would first jump to the top of the list
    /// showing the hidden message, then drop back into place when the lookup finished.
    private let lastVisibleTopMessages = Atomic<[EnginePeer.Id: EngineMessage]>(value: [:])
    /// Top messages whose conversation was already marked read here, so one arrival is acted on once
    /// however many list updates carry it.
    private let markedReadTopMessageIds = Atomic<Set<EngineMessage.Id>>(value: Set())

    init(context: AccountContext, queue: Queue) {
        self.context = context
        self.queue = queue
    }

    func apply(to update: ChatListNodeViewUpdate) -> Signal<ChatListNodeViewUpdate, NoError> {
        let filter = RGContentFilterState(accountPeerId: self.context.account.peerId)
        if filter.isEmpty {
            return .single(update)
        }

        // Only conversations whose entire preview is hidden need a replacement. Forum topic lists are
        // left alone: their rows share one peer, and both the cache and the lookup are per peer.
        var hiddenPreviewItems: [(peerId: EnginePeer.Id, topMessage: EngineMessage)] = []
        var visibleTopMessages: [EnginePeer.Id: EngineMessage] = [:]
        var visiblePeerIds = Set<EnginePeer.Id>()
        for item in update.list.items {
            guard case let .chatList(peerId) = item.id, let topMessage = item.messages.first else {
                continue
            }
            visiblePeerIds.insert(peerId)
            if item.messages.allSatisfy({ filter.shouldHide(message: $0) }) {
                hiddenPreviewItems.append((peerId, topMessage))
            } else {
                visibleTopMessages[peerId] = topMessage
            }
        }
        // Prune stale peer entries to keep memory bounded across long scrolling sessions.
        let _ = self.lastVisibleTopMessages.modify { current in
            var updated = current.count > 256 ? current.filter { visiblePeerIds.contains($0.key) } : current
            for (peerId, message) in visibleTopMessages {
                updated[peerId] = message
            }
            return updated
        }
        let cached = self.cache.modify { current in
            let updated = current.filter { peerId, entry in
                entry.filterGeneration == filter.generation && (current.count <= 256 || visiblePeerIds.contains(peerId))
            }
            if updated.count != current.count {
                return updated
            }
            return current
        }
        if hiddenPreviewItems.isEmpty {
            return .single(update)
        }

        let missing = hiddenPreviewItems.filter {
            guard let entry = cached[$0.peerId] else { return true }
            return entry.topMessageId != $0.topMessage.id || entry.filterGeneration != filter.generation
        }

        if missing.isEmpty {
            return .single(self.substituted(update: update, filter: filter, cache: cached))
        }

        // Stand-ins for the rows still waiting on a lookup; re-verify against current rules.
        let lastVisible = self.lastVisibleTopMessages.with { $0 }
        var provisional: [EnginePeer.Id: CacheEntry] = [:]
        for item in missing {
            if let message = lastVisible[item.peerId], message.index < item.topMessage.index, !filter.shouldHide(message: message) {
                provisional[item.peerId] = CacheEntry(topMessageId: item.topMessage.id, filterGeneration: filter.generation, replacement: message)
            }
        }
        func withProvisional(_ cache: [EnginePeer.Id: CacheEntry]) -> [EnginePeer.Id: CacheEntry] {
            var result = cache
            for (peerId, entry) in provisional {
                if result[peerId]?.topMessageId != entry.topMessageId || result[peerId]?.filterGeneration != entry.filterGeneration {
                    result[peerId] = entry
                }
            }
            return result
        }

        let topMessageIds = Dictionary(hiddenPreviewItems.map { ($0.peerId, $0.topMessage.id) }, uniquingKeysWith: { first, _ in first })
        let allMissingPeerIds = missing.map(\.peerId)

        func fetchRemaining(from startIndex: Int) -> Signal<ChatListNodeViewUpdate, NoError> {
            guard startIndex < allMissingPeerIds.count else {
                return .complete()
            }
            let endIndex = min(allMissingPeerIds.count, startIndex + rgPreviewLookupBatchLimit)
            let batchPeerIds = Array(allMissingPeerIds[startIndex ..< endIndex])
            let step = self.context.engine.messages.locallyStoredRecentMessages(peerIds: batchPeerIds, limit: rgPreviewLookbackLimit)
            |> deliverOn(self.queue)
            |> map { [weak self] recentMessages -> ChatListNodeViewUpdate in
                guard let self else {
                    return update
                }
                let updatedCache = self.cache.modify { current in
                    var current = current
                    for peerId in batchPeerIds {
                        guard let topMessageId = topMessageIds[peerId] else {
                            continue
                        }
                        let replacement = (recentMessages[peerId] ?? []).first(where: { !filter.shouldHide(message: $0) })
                        current[peerId] = CacheEntry(topMessageId: topMessageId, filterGeneration: filter.generation, replacement: replacement)
                    }
                    return current
                }
                self.markReadIfOnlyHiddenUnread(update: update, peerIds: Set(batchPeerIds), recentMessages: recentMessages, filter: filter)
                return self.substituted(update: update, filter: filter, cache: withProvisional(updatedCache))
            }
            if endIndex < allMissingPeerIds.count {
                return step |> then(fetchRemaining(from: endIndex))
            } else {
                return step
            }
        }

        // The un-looked-up update goes out first: rendering the list must never wait on Postbox.
        return .single(self.substituted(update: update, filter: filter, cache: withProvisional(cached)))
        |> then(fetchRemaining(from: 0))
    }

    /// Marks a conversation read when every one of its unread messages is hidden. Otherwise a hidden
    /// arrival brings back the unread badge of a chat the user has already read, with nothing new to
    /// find in it — and the tab and app icon badges count it too, which no per-row adjustment of the
    /// counters could reach. It is what reading the chat would do anyway: the history view already
    /// advances the read marker past trailing hidden messages once the user reaches the bottom.
    ///
    /// Only when this can be verified: the unread messages have to fall within the lookback, and a
    /// chat the user explicitly marked unread is left alone.
    private func markReadIfOnlyHiddenUnread(update: ChatListNodeViewUpdate, peerIds: Set<EnginePeer.Id>, recentMessages: [EnginePeer.Id: [EngineMessage]], filter: RGContentFilterState) {
        for item in update.list.items {
            guard case let .chatList(peerId) = item.id, peerIds.contains(peerId), let topMessage = item.messages.first else {
                continue
            }
            guard let readCounters = item.readCounters, readCounters.count > 0, !readCounters.markedUnread else {
                continue
            }
            let unreadCount = Int(readCounters.count)
            let messages = recentMessages[peerId] ?? []
            guard messages.first?.id == topMessage.id else {
                continue
            }
            let incoming = messages.filter { $0.flags.contains(.Incoming) }
            guard incoming.count >= unreadCount, incoming.prefix(unreadCount).allSatisfy({ filter.shouldHide(message: $0) }) else {
                continue
            }
            let oldestUnread = incoming[unreadCount - 1]
            let alreadyMarked = self.markedReadTopMessageIds.with { $0.contains(topMessage.id) }
            guard !alreadyMarked else {
                continue
            }
            // Verify there is no storage hole between the read marker / oldest checked unread and topMessage.
            let _ = (self.context.account.postbox.transaction { transaction -> Bool in
                let holes = transaction.getHoles(peerId: peerId, namespace: topMessage.id.namespace)
                let topId = Int(topMessage.id.id)
                var lowerBound = Int(oldestUnread.id.id)
                if let readState = transaction.getCombinedPeerReadState(peerId),
                   let namespaceState = readState.states.first(where: { $0.0 == topMessage.id.namespace }),
                   case let .idBased(maxIncomingReadId, _, _, _, _) = namespaceState.1, maxIncomingReadId > 0 {
                    lowerBound = min(lowerBound, Int(maxIncomingReadId))
                }
                if lowerBound <= topId && holes.intersects(integersIn: lowerBound ... topId) {
                    return false
                }
                return true
            }
            |> mapToSignal { [weak self] canMarkRead -> Signal<Void, NoError> in
                guard let self, canMarkRead else { return .complete() }
                var isNew = false
                let _ = self.markedReadTopMessageIds.modify { current in
                    var current = current
                    if current.count > 512 {
                        current.removeAll(keepingCapacity: true)
                    }
                    isNew = current.insert(topMessage.id).inserted
                    return current
                }
                guard isNew else { return .complete() }
                return self.context.engine.messages.applyMaxReadIndexInteractively(index: topMessage.index)
            }).startStandalone()
        }
    }

    private func substituted(update: ChatListNodeViewUpdate, filter: RGContentFilterState, cache: [EnginePeer.Id: CacheEntry]) -> ChatListNodeViewUpdate {
        // The oldest unpinned row, as Postbox ordered it. Paging towards older conversations is
        // anchored on the first item of the list (ChatListNode.displayedItemRangeChanged), so a row
        // re-indexed below it would become the anchor and the next page would skip conversations.
        var pagingFloor: EngineMessage.Index?
        if update.list.hasEarlier {
            for item in update.list.items {
                if case let .chatList(index) = item.index, index.pinningIndex == nil {
                    pagingFloor = index.messageIndex
                    break
                }
            }
        }

        var items = update.list.items
        var didSubstitute = false
        var didReindex = false
        for index in 0 ..< items.count {
            let item = items[index]
            guard case let .chatList(peerId) = item.id, let topMessage = item.messages.first, item.messages.allSatisfy({ filter.shouldHide(message: $0) }) else {
                continue
            }
            // Without a completed lookup matching this filter generation the row keeps its original preview rather than blanking.
            guard let entry = cache[peerId], entry.topMessageId == topMessage.id, entry.filterGeneration == filter.generation else {
                continue
            }
            didSubstitute = true

            // Postbox places the row by its top message, which is the hidden one, so left alone a row
            // previewing an old message sits above rows with newer ones. Place it by the message it
            // now previews instead — but only when the top message is what placed it: a pinned row,
            // or one placed by something newer such as a draft, keeps its index.
            var itemIndex = item.index
            if let replacement = entry.replacement, case let .chatList(chatListIndex) = item.index, chatListIndex.pinningIndex == nil, chatListIndex.messageIndex == topMessage.index {
                var messageIndex = replacement.index
                if let pagingFloor, messageIndex < pagingFloor {
                    let clampedTimestamp = (messageIndex.id < pagingFloor.id && pagingFloor.timestamp < Int32.max) ? (pagingFloor.timestamp + 1) : pagingFloor.timestamp
                    messageIndex = EngineMessage.Index(id: messageIndex.id, timestamp: clampedTimestamp)
                    if messageIndex < pagingFloor {
                        messageIndex = pagingFloor
                    }
                }
                itemIndex = .chatList(EngineChatList.Item.Index.ChatList(pinningIndex: nil, messageIndex: messageIndex))
                didReindex = true
            }

            items[index] = EngineChatList.Item(
                id: item.id,
                index: itemIndex,
                messages: entry.replacement.flatMap { [$0] } ?? [],
                readCounters: item.readCounters,
                isMuted: item.isMuted,
                draft: item.draft,
                threadData: item.threadData,
                renderedPeer: item.renderedPeer,
                presence: item.presence,
                hasUnseenMentions: item.hasUnseenMentions,
                hasUnseenReactions: item.hasUnseenReactions,
                hasUnseenPollVotes: item.hasUnseenPollVotes,
                forumTopicData: item.forumTopicData,
                topForumTopicItems: item.topForumTopicItems,
                hasFailed: item.hasFailed,
                isContact: item.isContact,
                autoremoveTimeout: item.autoremoveTimeout,
                storyStats: item.storyStats,
                displayAsTopicList: item.displayAsTopicList,
                isPremiumRequiredToMessage: item.isPremiumRequiredToMessage,
                mediaDraftContentType: item.mediaDraftContentType,
                isSpam: item.isSpam
            )
        }

        if !didSubstitute {
            return update
        }
        if didReindex {
            // The list is consumed in index order, and diffed against the previous one on that basis.
            items.sort(by: { $0.index < $1.index })
        }

        return ChatListNodeViewUpdate(
            list: EngineChatList(
                items: items,
                groupItems: update.list.groupItems,
                additionalItems: update.list.additionalItems,
                hasEarlier: update.list.hasEarlier,
                hasLater: update.list.hasLater,
                isLoading: update.list.isLoading
            ),
            type: update.type,
            scrollPosition: update.scrollPosition
        )
    }
}

// MARK: Regram — shared preview-filter pipeline for both legacy ChatListNode and ChatListV2PageData.
public final class RGChatListPreviewFilterPipeline {
    private let queue: Queue
    private let previewSubstitution: RGChatListPreviewSubstitution
    private let adPreview: RGChatListAdPreview
    private let loadingState = RGChatListLoadingState()

    public init(context: AccountContext, queue: Queue) {
        self.queue = queue
        self.previewSubstitution = RGChatListPreviewSubstitution(context: context, queue: queue)
        self.adPreview = RGChatListAdPreview(context: context, queue: queue)
    }

    public func apply(to update: ChatListNodeViewUpdate) -> Signal<ChatListNodeViewUpdate, NoError> {
        var first = true
        let queue = self.queue
        let previewSubstitution = self.previewSubstitution
        let adPreview = self.adPreview
        return (Signal<Void, NoError>.single(()) |> then(rgContentFilterSettingsDidChange() |> deliverOn(queue)))
        |> mapToSignal { _ -> Signal<ChatListNodeViewUpdate, NoError> in
            let value = first ? update : ChatListNodeViewUpdate(list: update.list, type: .Generic, scrollPosition: nil)
            first = false
            return previewSubstitution.apply(to: value)
            |> mapToSignal { adPreview.apply(to: $0) }
        }
        |> rgChatListPreviewUpdates()
    }

    public func apply(to updates: Signal<ChatListNodeViewUpdate, NoError>, filter: ChatListFilter?) -> Signal<ChatListNodeViewUpdate, NoError> {
        let loadingState = self.loadingState
        return updates
        |> map { loadingState.apply(to: $0, filter: filter) }
        |> mapToSignal { [self] update in
            self.apply(to: update)
        }
        |> rgDeduplicateChatListUpdates()
    }

    // MARK: Regram — expose raw Postbox indices alongside substituted display rows so ChatListV2
    // paging always anchors on real Postbox indices rather than clamped visual-order indices.
    public func applyPreservingRawIndices(to updates: Signal<ChatListNodeViewUpdate, NoError>, filter: ChatListFilter?) -> Signal<(ChatListNodeViewUpdate, [EnginePeer.Id: EngineChatList.Item.Index]), NoError> {
        let loadingState = self.loadingState
        return updates
        |> map { loadingState.apply(to: $0, filter: filter) }
        |> mapToSignal { [self] update in
            var rawIndices: [EnginePeer.Id: EngineChatList.Item.Index] = [:]
            rawIndices.reserveCapacity(update.list.items.count)
            for item in update.list.items {
                if case let .chatList(peerId) = item.id {
                    rawIndices[peerId] = item.index
                }
            }
            return self.apply(to: update)
            |> map { ($0, rawIndices) }
        }
        |> { signal in
            Signal { subscriber in
                var previous: EngineChatList?
                return signal.start(next: { update, rawIndices in
                    if let previous, previous == update.list, update.type == .Generic, update.scrollPosition == nil {
                        return
                    }
                    previous = update.list
                    subscriber.putNext((update, rawIndices))
                }, completed: { subscriber.putCompletion() })
            }
        }
    }
}
