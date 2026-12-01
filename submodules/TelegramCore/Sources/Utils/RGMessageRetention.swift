// MARK: Regram — distinguish confirmed server deletion from unavailable history.
import Postbox
import RGSimpleSettings

func rgMarkMessageRevoked(transaction: Transaction, id: MessageId, reason: RGRevokedMessageAttribute.Reason = .revoked) {
    transaction.updateMessage(id, update: { message in
        let old = message.attributes.first(where: { $0 is RGRevokedMessageAttribute }) as? RGRevokedMessageAttribute
        // A later explicit deletion can promote an unavailable record, never the reverse.
        if let old, old.reason == .revoked || old.reason == reason { return .skip }
        var attributes = message.attributes.filter { !($0 is RGRevokedMessageAttribute) }
        attributes.append(RGRevokedMessageAttribute(date: old?.date ?? message.timestamp, reason: reason))
        return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media))
    })
}

func rgRetainDeletedMessageRange(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace, maxId: Int32, deleteExcluded: (([MessageId]) -> Void)? = nil) -> Bool {
    let settings = RGSimpleSettings.shared
    guard settings.isAntiRevokeEnabled(forPeer: peerId.toInt64()) else { return false }
    // Query the id index for this peer/range; no full history rendering or database scan.
    let ids = transaction.rgMessageIdsInRange(peerId: peerId, namespace: namespace, minId: 1, maxId: maxId)
    guard settings.antiRevokeIgnoreBots else {
        for id in ids {
            rgMarkMessageRevoked(transaction: transaction, id: id)
        }
        return true
    }
    var retained: [MessageId] = []
    var excluded: [MessageId] = []
    for id in ids {
        if rgShouldRetainRevokedMessage(transaction: transaction, id: id) {
            retained.append(id)
        } else {
            excluded.append(id)
        }
    }
    if retained.isEmpty {
        if !excluded.isEmpty {
            return false
        }
        if peerId.namespace == Namespaces.Peer.CloudUser,
           let user = transaction.getPeer(peerId) as? TelegramUser,
           user.botInfo != nil {
            return false
        }
        return true
    }
    for id in retained {
        rgMarkMessageRevoked(transaction: transaction, id: id)
    }
    if !excluded.isEmpty {
        deleteExcluded?(excluded)
    }
    return true
}
