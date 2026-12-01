// MARK: Regram — bounded local context for the opt-in LLM translation backend.
import Foundation
import Postbox
import RGSimpleSettings

func rgTranslationContext(transaction: Transaction, messageId: MessageId) -> [String] {
    guard RGSimpleSettings.shared.translationBackendEnum == .llm,
          RGSimpleSettings.shared.translationLLMUseContext,
          messageId.peerId.namespace != Namespaces.Peer.SecretChat,
          let message = transaction.getMessage(messageId) else { return [] }
    if let peer = transaction.getPeer(messageId.peerId) {
        if let channel = peer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
            return []
        }
        if let group = peer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
            return []
        }
    }
    if let cachedUserData = transaction.getPeerCachedData(peerId: messageId.peerId) as? CachedUserData,
       cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled) {
        return []
    }
    let lowerBound = MessageIndex.lowerBound(peerId: messageId.peerId, namespace: messageId.namespace)
    let earlier: [Message]
    if let threadId = message.threadId {
        earlier = transaction.getMessagesWithThreadId(peerId: messageId.peerId, namespace: messageId.namespace, threadId: threadId, from: message.index, includeFrom: false, to: lowerBound, limit: 20)
    } else {
        earlier = transaction.getMessages(peerId: messageId.peerId, namespace: messageId.namespace, from: message.index, includeFrom: false, to: lowerBound, limit: 20)
    }
    return earlier.filter { previous in
        guard !previous.text.isEmpty,
              !previous.flags.contains(.CopyProtected),
              !previous.containsSecretMedia,
              !previous.media.contains(where: { $0 is TelegramMediaAction }),
              !previous.attributes.contains(where: { $0 is RGRevokedMessageAttribute || $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) else {
            return false
        }
        return true
    }.sorted { $0.index < $1.index }.suffix(5).map { String($0.text.prefix(800)) }
}
