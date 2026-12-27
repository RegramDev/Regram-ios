import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit
import EncryptionProvider

/// The chat list: chat inclusion, pinned chats and pinned saved chats, chat folders.
extension ReplayContext {
    /// `updatePeerChatInclusionWithMinTimestamp` only raises the stored minimum and never includes a peer that isn't, so
    /// a left channel stays out and a dialog whose message is already stored keeps its index.
    func applyRaiseChatListMinTimestamp(_ peerId: PeerId, _ timestamp: Int32) {
        updatePeerChatInclusionWithMinTimestamp(transaction: transaction, id: peerId, minTimestamp: timestamp, forceRootGroupIfNotExists: false)
    }

    /// Lowers a channel's minimum timestamp back to its join date, the value `updatePeers` keeps for it, once the
    /// channel's poll or reset is replayed. A minimum at or below the join date is left alone.
    func applyRestoreChatListMinTimestamp(_ peerId: PeerId) {
        guard let channel = transaction.getPeer(peerId) as? TelegramChannel, case let .ifHasMessagesOrOneOf(groupId, pinningIndex, minTimestamp?) = transaction.getPeerChatListInclusion(peerId), minTimestamp > channel.creationDate else {
            return
        }
        transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: pinningIndex, minTimestamp: channel.creationDate))
    }

    func applyUpdatePeerChatInclusion(_ peerId: PeerId, _ serverGroupId: PeerGroupId, _ changedGroup: Bool) {
        let groupId = rgResolveChatListGroup(transaction: transaction, peerId: peerId, serverGroup: serverGroupId) // MARK: Regram
        if shouldExcludePeerFromChatList(transaction: transaction, peerId: peerId) {
            rgRememberChatListPlacement(transaction: transaction, peerId: peerId, group: groupId) // MARK: Regram
            transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
        } else {
            let currentInclusion = transaction.getPeerChatListInclusion(peerId)
            var currentPinningIndex: UInt16?
            var currentMinTimestamp: Int32?
            switch currentInclusion {
                case let .ifHasMessagesOrOneOf(currentGroupId, pinningIndex, minTimestamp):
                    if currentGroupId == groupId {
                        currentPinningIndex = pinningIndex
                    }
                    currentMinTimestamp = minTimestamp
                default:
                    break
            }
            transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: currentPinningIndex, minTimestamp: currentMinTimestamp))
        }
        if changedGroup {
            // The server's folder update: a chat-list page requested before it writes no folder for the chat.
            transaction.noteChatListFolderChange(peerId)
            invalidateGroupStats.insert(Namespaces.PeerGroup.archive)
        }
    }
    
    func applyUpdatePinnedItemIds(_ groupId: PeerGroupId, _ pinnedOperation: AccountStateUpdatePinnedItemIdsOperation) {
        switch pinnedOperation {
            case let .pin(itemId):
                switch itemId {
                    case let .peer(peerId):
                        // MARK: Regram — stale live updates must not undo a pending archive.
                        if rgResolveChatListGroup(transaction: transaction, peerId: peerId, serverGroup: groupId) != groupId { break }
                        if transaction.getPeer(peerId) == nil || transaction.getPeerChatListInclusion(peerId) == .notIncluded {
                            addSynchronizePinnedChatsOperation(transaction: transaction, groupId: groupId)
                        } else {
                            var currentItemIds = transaction.getPinnedItemIds(groupId: groupId)
                            if !currentItemIds.contains(.peer(peerId)) {
                                currentItemIds.insert(.peer(peerId), at: 0)
                                transaction.setPinnedItemIds(groupId: groupId, itemIds: currentItemIds)
                                // MARK: Regram — reconcile overflow when a remote pin pushes an existing pin past the server quota.
                                let limit = rgServerPinnedChatLimit(transaction: transaction, accountPeerId: accountPeerId, groupId: groupId)
                                rgSetLocalOverflowPinnedItemIds(transaction: transaction, rgSplitPinnedItemIds(currentItemIds, limit: limit).overflow, accountPeerId: accountPeerId, groupId: groupId)
                            }
                        }
                }
            case let .unpin(itemId):
                // MARK: Regram — local overflow pins are not controlled by the server.
                if rgLocalOverflowPinnedItemIds(transaction: transaction, accountPeerId: accountPeerId, groupId: groupId).contains(itemId) { break }
                switch itemId {
                    case let .peer(peerId):
                        var currentItemIds = transaction.getPinnedItemIds(groupId: groupId)
                        if let index = currentItemIds.firstIndex(of: .peer(peerId)) {
                            currentItemIds.remove(at: index)
                            transaction.setPinnedItemIds(groupId: groupId, itemIds: currentItemIds)
                        } else {
                            addSynchronizePinnedChatsOperation(transaction: transaction, groupId: groupId)
                        }
                }
            case let .reorder(itemIds):
                let currentItemIds = transaction.getPinnedItemIds(groupId: groupId)
                // MARK: Regram
                let localOverflow = rgLocalOverflowPinnedItemIds(transaction: transaction, accountPeerId: accountPeerId, groupId: groupId)
                if Set(itemIds) == Set(currentItemIds).subtracting(localOverflow) {
                    // A queued local pinned change (a reorder) is kept, its base moved to the pushed order (M6b).
                    // Guarded by the pinned lists' writes answered since the batch's state was read (owner, 2026-11-05:
                    // "Epoch guard, both (Recommended)").
                    setServerPinnedItemIds(transaction: transaction, groupId: groupId, server: itemIds, since: finalState.state.pinnedItemsWriteMark, accountPeerId: accountPeerId)
                } else {
                    addSynchronizePinnedChatsOperation(transaction: transaction, groupId: groupId)
                }
            case .sync:
                addSynchronizePinnedChatsOperation(transaction: transaction, groupId: groupId)
        }
    }
    
    func applyUpdatePinnedSavedItemIds(_ pinnedOperation: AccountStateUpdatePinnedItemIdsOperation) {
        switch pinnedOperation {
        case let .pin(itemId):
            switch itemId {
            case let .peer(peerId):
                var currentItemIds = transaction.getPeerPinnedThreads(peerId: accountPeerId)
                if !currentItemIds.contains(peerId.toInt64()) {
                    currentItemIds.insert(peerId.toInt64(), at: 0)
                    transaction.setPeerPinnedThreads(peerId: accountPeerId, threadIds: currentItemIds)
                }
            }
        case let .unpin(itemId):
            switch itemId {
            case let .peer(peerId):
                var currentItemIds = transaction.getPeerPinnedThreads(peerId: accountPeerId)
                if let index = currentItemIds.firstIndex(of: peerId.toInt64()) {
                    currentItemIds.remove(at: index)
                    transaction.setPeerPinnedThreads(peerId: accountPeerId, threadIds: currentItemIds)
                } else {
                    addSynchronizePinnedSavedChatsOperation(transaction: transaction, accountPeerId: accountPeerId)
                }
            }
        case let .reorder(itemIds):
            let itemIds = itemIds.compactMap({
                switch $0 {
                case let .peer(peerId):
                    return peerId
                }
            })
            let currentItemIds = transaction.getPeerPinnedThreads(peerId: accountPeerId)
            if Set(itemIds) == Set(currentItemIds.map(PeerId.init)) {
                // A local change still queued is kept, its base moved to the pushed order (decision 7; owner, 2026-11-03:
                // "Fix the loop, both paths (Recommended)"): the push wrote over a local reorder not yet sent.
                setServerSavedChatsPinnedThreads(transaction: transaction, accountPeerId: accountPeerId, server: itemIds.map { $0.toInt64() })
            } else {
                addSynchronizePinnedSavedChatsOperation(transaction: transaction, accountPeerId: accountPeerId)
            }
        case .sync:
            addSynchronizePinnedSavedChatsOperation(transaction: transaction, accountPeerId: accountPeerId)
        }
    }
    
    func applySyncChatListFilters() {
        syncChatListFilters = true
    }
    
    /// A pushed order of the folders. It moves the stored base's order (`remoteFilters`) only, the base's other entries
    /// as they were (the truth server's chat folders, finding P; owner, 2026-11-04: "Base per pushed item
    /// (Recommended)"), and the app's order unless the app reordered them itself and has not sent it (its order is not
    /// the base's followed by the folders it made), so an unsent local change stays a difference the folders' sync sends.
    /// It set the base to the whole local list, so the next sync found nothing to send and took the server's.
    func applyUpdateChatListFilterOrder(_ order: [Int32]) {
        if !syncChatListFilters {
            let accountUser = transaction.getPeer(accountPeerId) as? TelegramUser // MARK: Regram
            let isKnownNonPremium = accountUser.map { !$0.rgIsRealPremium } ?? false // MARK: Regram
            let isKnownRealPremium = accountUser?.rgIsRealPremium ?? false // MARK: Regram
            let _ = updateChatListFiltersState(transaction: transaction, { state in
                var state = state
                if Set(state.filters.map { $0.id }) == Set(order) {
                    let position: (ChatListFilter) -> Int = { filter in
                        return order.firstIndex(of: filter.id) ?? order.count
                    }
                    let reordered: ([ChatListFilter]) -> [ChatListFilter] = { filters in
                        return filters.enumerated().sorted(by: { lhs, rhs in
                            let lhsPosition = position(lhs.element)
                            let rhsPosition = position(rhs.element)
                            if lhsPosition != rhsPosition {
                                return lhsPosition < rhsPosition
                            }
                            return lhs.offset < rhs.offset
                        }).map { $0.element }
                    }
                    let ignoreLocalAllChatsOrder = isKnownNonPremium && state.localAllChatsIndex != nil // MARK: Regram
                    if let remoteFilters = state.remoteFilters {
                        let localIds = ignoreLocalAllChatsOrder ? state.filters.map { $0.id }.rgWithAllChatsIdFirst() : state.filters.map { $0.id } // MARK: Regram
                        let baseIds = ignoreLocalAllChatsOrder ? remoteFilters.map { $0.id }.rgWithAllChatsIdFirst() : remoteFilters.map { $0.id } // MARK: Regram
                        let reorderedLocally = localIds != baseIds.filter { localIds.contains($0) } + localIds.filter { !baseIds.contains($0) }
                        if !reorderedLocally {
                            if isKnownRealPremium { // MARK: Regram
                                state.localAllChatsIndex = nil
                            }
                            state.filters = reordered(state.filters)
                        }
                        state.remoteFilters = reordered(remoteFilters)
                    } else {
                        if isKnownRealPremium { // MARK: Regram
                            state.localAllChatsIndex = nil
                        }
                        state.filters = reordered(state.filters)
                        state.remoteFilters = state.filters
                    }
                } else {
                    syncChatListFilters = true
                }
                return state
            })
        }
    }
    
    /// A pushed folder, or its deletion. It moves the stored base for that folder only (finding P), and the app's copy
    /// unless the app changed the folder itself and has not sent it (its copy is not the base's), whose copy wins (the
    /// owner, 2026-11-04: "App's folder wins (Recommended)") and is sent by the next sync. A deletion removes both (a
    /// deletion wins). Before any sync (no base) the push is the app's folder and base, as it was.
    func applyUpdateChatListFilter(_ id: Int32, _ filter: Api.DialogFilter?) {
        if !syncChatListFilters {
            let _ = updateChatListFiltersState(transaction: transaction, { state in
                var state = state
                if let index = state.filters.firstIndex(where: { $0.id == id }) {
                    guard let remoteFilters = state.remoteFilters else {
                        if let filter = filter {
                            let pushed = ChatListFilter(apiFilter: filter).withLocalOnlyPeers(from: state.filters[index])
                            state.filters[index] = pushed
                            // MARK: Regram — fetch dialogs/peers for any newly pushed folder chat absent locally.
                            if case let .filter(_, _, _, data) = pushed {
                                for peerId in data.includePeers.pinnedPeers + data.includePeers.peers {
                                    if !isLocalOnlyChatListFilterPeer(peerId) && (transaction.getPeer(peerId) == nil || transaction.getPeerChatListIndex(peerId) == nil) {
                                        syncChatListFilters = true
                                        break
                                    }
                                }
                            }
                        } else {
                            let previousFilters = state.filters // MARK: Regram
                            state.filters.remove(at: index)
                            state.adjustLocalAllChatsPosition(from: previousFilters, to: state.filters) // MARK: Regram
                        }
                        state.remoteFilters = state.filters
                        return state
                    }
                    var base = remoteFilters
                    let baseIndex = base.firstIndex(where: { $0.id == id })
                    if let filter = filter {
                        let pushed = ChatListFilter(apiFilter: filter).withLocalOnlyPeers(from: state.filters[index])
                        if let baseIndex, state.matchesIgnoringLocalTagColor(state.filters[index], base[baseIndex]) { // MARK: Regram
                            state.filters[index] = pushed
                        }
                        if let baseIndex {
                            base[baseIndex] = pushed
                        } else {
                            base.append(pushed)
                        }
                        // MARK: Regram — fetch dialogs/peers for any newly pushed folder chat absent locally.
                        if case let .filter(_, _, _, data) = pushed {
                            for peerId in data.includePeers.pinnedPeers + data.includePeers.peers {
                                if !isLocalOnlyChatListFilterPeer(peerId) && (transaction.getPeer(peerId) == nil || transaction.getPeerChatListIndex(peerId) == nil) {
                                    syncChatListFilters = true
                                    break
                                }
                            }
                        }
                    } else {
                        let previousFilters = state.filters // MARK: Regram
                        state.filters.remove(at: index)
                        state.adjustLocalAllChatsPosition(from: previousFilters, to: state.filters) // MARK: Regram
                        if let baseIndex {
                            base.remove(at: baseIndex)
                        }
                    }
                    state.remoteFilters = base
                } else {
                    syncChatListFilters = true
                }
                return state
            })
        }
    }
}
