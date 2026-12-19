// MARK: Regram — scan and safely leave long-inactive groups and channels with optional server verification.
import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

public struct RGInactiveChatCandidate: Equatable, Identifiable {
    public var id: EnginePeer.Id { self.peerId }
    public let peerId: EnginePeer.Id
    public let peer: EnginePeer
    public let title: String
    public let username: String?
    public let isChannel: Bool
    public let isSupergroup: Bool
    public let isArchived: Bool
    public let isPinned: Bool
    public let isCreator: Bool
    public let isAdmin: Bool
    public var unreadCount: Int32
    public var lastMessageTimestamp: Int32
    public var serverVerified: Bool
    public var hasNoLocalMessages: Bool

    public var isSafeToAutoSelect: Bool {
        return !self.isCreator && !self.isAdmin && !self.isPinned && self.unreadCount == 0
    }

    public init(
        peerId: EnginePeer.Id,
        peer: EnginePeer,
        title: String,
        username: String?,
        isChannel: Bool,
        isSupergroup: Bool,
        isArchived: Bool,
        isPinned: Bool,
        isCreator: Bool,
        isAdmin: Bool,
        unreadCount: Int32,
        lastMessageTimestamp: Int32,
        serverVerified: Bool,
        hasNoLocalMessages: Bool
    ) {
        self.peerId = peerId
        self.peer = peer
        self.title = title
        self.username = username
        self.isChannel = isChannel
        self.isSupergroup = isSupergroup
        self.isArchived = isArchived
        self.isPinned = isPinned
        self.isCreator = isCreator
        self.isAdmin = isAdmin
        self.unreadCount = unreadCount
        self.lastMessageTimestamp = lastMessageTimestamp
        self.serverVerified = serverVerified
        self.hasNoLocalMessages = hasNoLocalMessages
    }
}

public struct RGInactiveChatsScanResult: Equatable {
    public let candidates: [RGInactiveChatCandidate]
    public let hasListHoles: Bool

    public init(candidates: [RGInactiveChatCandidate], hasListHoles: Bool) {
        self.candidates = candidates
        self.hasListHoles = hasListHoles
    }
}

public struct RGInactiveChatServerInfo: Equatable {
    public let lastMessageTimestamp: Int32
    public let unreadCount: Int32
    public let stillMember: Bool
    public let isEmptyDialog: Bool

    public init(lastMessageTimestamp: Int32, unreadCount: Int32, stillMember: Bool, isEmptyDialog: Bool) {
        self.lastMessageTimestamp = lastMessageTimestamp
        self.unreadCount = unreadCount
        self.stillMember = stillMember
        self.isEmptyDialog = isEmptyDialog
    }
}

public func rgScanLocalInactiveChats(account: Account, includeArchived: Bool) -> Signal<RGInactiveChatsScanResult, NoError> {
    return account.postbox.transaction { transaction -> RGInactiveChatsScanResult in
        var groupIds: [PeerGroupId] = [.root]
        if includeArchived {
            groupIds.append(Namespaces.PeerGroup.archive)
        }

        var hasHoles = false
        var seenPeerIds = Set<PeerId>()
        var candidates: [RGInactiveChatCandidate] = []

        for groupId in groupIds {
            if transaction.doesChatListGroupContainHoles(groupId: groupId) {
                hasHoles = true
            }
            for peerId in transaction.chatListGetAllPeerIds(groupId: groupId) {
                guard seenPeerIds.insert(peerId).inserted else { continue }
                guard let peer = transaction.getPeer(peerId) else { continue }

                let title: String
                let username: String?
                let isChannel: Bool
                let isSupergroup: Bool
                let isCreator: Bool
                let isAdmin: Bool

                if let group = peer as? TelegramGroup {
                    guard group.membership == .Member,
                          !group.flags.contains(.deactivated),
                          group.migrationReference == nil else {
                        continue
                    }
                    title = group.title
                    username = nil
                    isChannel = false
                    isSupergroup = false
                    switch group.role {
                    case .creator:
                        isCreator = true
                        isAdmin = false
                    case .admin:
                        isCreator = false
                        isAdmin = true
                    case .member:
                        isCreator = false
                        isAdmin = false
                    }
                } else if let channel = peer as? TelegramChannel {
                    guard channel.participationStatus == .member,
                          !channel.flags.contains(.isMonoforum) else {
                        continue
                    }
                    title = channel.title
                    username = channel.usernames.first(where: { $0.isActive })?.username ?? channel.username
                    switch channel.info {
                    case .broadcast:
                        isChannel = true
                        isSupergroup = false
                    case .group:
                        isChannel = false
                        isSupergroup = true
                    }
                    isCreator = channel.flags.contains(.isCreator)
                    isAdmin = !isCreator && channel.adminRights != nil
                } else {
                    continue
                }

                let indexPair = transaction.getPeerChatListIndex(peerId)
                let isArchived = (indexPair?.0 ?? groupId) == Namespaces.PeerGroup.archive
                let isPinned = indexPair?.1.pinningIndex != nil
                let chatListTimestamp = indexPair?.1.messageIndex.timestamp ?? 0
                let topMessageIndex = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud)
                let lastTimestamp = max(chatListTimestamp, topMessageIndex?.timestamp ?? 0)
                let unreadCount = transaction.getCombinedPeerReadState(peerId)?.count ?? 0

                candidates.append(RGInactiveChatCandidate(
                    peerId: peerId,
                    peer: EnginePeer(peer),
                    title: title,
                    username: username,
                    isChannel: isChannel,
                    isSupergroup: isSupergroup,
                    isArchived: isArchived,
                    isPinned: isPinned,
                    isCreator: isCreator,
                    isAdmin: isAdmin,
                    unreadCount: unreadCount,
                    lastMessageTimestamp: lastTimestamp,
                    serverVerified: false,
                    hasNoLocalMessages: topMessageIndex == nil
                ))
            }
        }

        // Oldest activity first so the most stale chats appear at the top.
        candidates.sort { lhs, rhs in
            if lhs.lastMessageTimestamp != rhs.lastMessageTimestamp {
                return lhs.lastMessageTimestamp < rhs.lastMessageTimestamp
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        return RGInactiveChatsScanResult(candidates: candidates, hasListHoles: hasHoles)
    }
}

public func rgVerifyInactiveChatsOnServer(account: Account, peerIds: [EnginePeer.Id]) -> Signal<[EnginePeer.Id: RGInactiveChatServerInfo], NoError> {
    guard !peerIds.isEmpty else {
        return .single([:])
    }

    let batchSize = 40
    var batches: [[EnginePeer.Id]] = []
    var start = 0
    while start < peerIds.count {
        let end = min(peerIds.count, start + batchSize)
        batches.append(Array(peerIds[start ..< end]))
        start = end
    }

    func fetchBatch(_ ids: [EnginePeer.Id]) -> Signal<[EnginePeer.Id: RGInactiveChatServerInfo], NoError> {
        return account.postbox.transaction { transaction -> [Api.InputDialogPeer] in
            var inputPeers: [Api.InputDialogPeer] = []
            for peerId in ids {
                if let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) {
                    inputPeers.append(.inputDialogPeer(.init(peer: inputPeer)))
                }
            }
            return inputPeers
        }
        |> mapToSignal { inputPeers -> Signal<[EnginePeer.Id: RGInactiveChatServerInfo], NoError> in
            guard !inputPeers.isEmpty else { return .single([:]) }
            return account.network.request(Api.functions.messages.getPeerDialogs(peers: inputPeers))
            |> map { result -> [EnginePeer.Id: RGInactiveChatServerInfo] in
                var infoByPeer: [EnginePeer.Id: RGInactiveChatServerInfo] = [:]
                switch result {
                case let .peerDialogs(peerDialogsData):
                    var maxTimestampByPeer: [PeerId: Int32] = [:]
                    for apiMessage in peerDialogsData.messages {
                        if let storeMessage = StoreMessage(apiMessage: apiMessage, accountPeerId: account.peerId, peerIsForum: false) {
                            let peerId = storeMessage.id.peerId
                            let existing = maxTimestampByPeer[peerId] ?? 0
                            if storeMessage.timestamp > existing {
                                maxTimestampByPeer[peerId] = storeMessage.timestamp
                            }
                        }
                    }

                    var membershipByPeer: [PeerId: Bool] = [:]
                    for chat in peerDialogsData.chats {
                        if let parsed = parseTelegramGroupOrChannel(chat: chat) {
                            if let group = parsed as? TelegramGroup {
                                membershipByPeer[group.id] = group.membership == .Member && !group.flags.contains(.deactivated)
                            } else if let channel = parsed as? TelegramChannel {
                                membershipByPeer[channel.id] = channel.participationStatus == .member
                            }
                        }
                    }

                    for dialog in peerDialogsData.dialogs {
                        switch dialog {
                        case let .dialog(dialogData):
                            let peerId = dialogData.peer.peerId
                            let timestamp = maxTimestampByPeer[peerId] ?? 0
                            let stillMember = membershipByPeer[peerId] ?? true
                            infoByPeer[peerId] = RGInactiveChatServerInfo(
                                lastMessageTimestamp: timestamp,
                                unreadCount: dialogData.unreadCount,
                                stillMember: stillMember,
                                isEmptyDialog: dialogData.topMessage == 0
                            )
                        case .dialogCommunity, .dialogFolder:
                            break
                        }
                    }
                }
                return infoByPeer
            }
            |> `catch` { _ -> Signal<[EnginePeer.Id: RGInactiveChatServerInfo], NoError> in
                return .single([:])
            }
        }
    }

    var accumulated: Signal<[EnginePeer.Id: RGInactiveChatServerInfo], NoError> = .single([:])
    for batch in batches {
        accumulated = accumulated
        |> mapToSignal { current in
            return fetchBatch(batch)
            |> map { next in
                var merged = current
                for (peerId, info) in next {
                    merged[peerId] = info
                }
                return merged
            }
        }
    }
    return accumulated
}

public func rgLeaveInactiveChats(account: Account, peerIds: [EnginePeer.Id]) -> Signal<(left: Int, failed: Int), NoError> {
    guard !peerIds.isEmpty else {
        return .single((0, 0))
    }
    return account.postbox.transaction { transaction -> (left: Int, failed: Int) in
        var leftCount = 0
        var failedCount = 0
        for peerId in peerIds {
            guard let peer = transaction.getPeer(peerId) else {
                failedCount += 1
                continue
            }
            if let group = peer as? TelegramGroup {
                guard group.membership == .Member, !group.flags.contains(.deactivated) else {
                    failedCount += 1
                    continue
                }
            } else if let channel = peer as? TelegramChannel {
                guard channel.participationStatus == .member else {
                    failedCount += 1
                    continue
                }
            } else {
                failedCount += 1
                continue
            }
            // MARK: Regram — ALWAYS pass deleteGloballyIfPossible: false so owned channels/groups are never destroyed.
            _internal_removePeerChat(
                account: account,
                transaction: transaction,
                mediaBox: account.postbox.mediaBox,
                peerId: peerId,
                reportChatSpam: false,
                deleteGloballyIfPossible: false
            )
            leftCount += 1
        }
        return (leftCount, failedCount)
    }
}
