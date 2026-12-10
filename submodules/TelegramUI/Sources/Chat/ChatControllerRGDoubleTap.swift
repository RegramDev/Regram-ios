import Foundation
import TelegramCore
import AccountContext
import ChatPresentationInterfaceState
import ChatControllerInteraction
import TextSelectionNode
import RGSimpleSettings
import TextProcessingScreen
import ChatRichTextEditorComposer
import SwiftSignalKit
import UndoUI

// MARK: Regram — the double-tap actions that need the chat controller (RGDoubleTapMessageAction).
// The item node handles the reaction and the menu itself and hands the rest back here.
extension ChatControllerImpl {
    func rgCanEditMessage(_ message: EngineRawMessage) -> Bool {
        if case .pinnedMessages = self.subject {
            return false
        }
        // A basic group's messages shown in the supergroup it migrated to cannot be edited there.
        let isMigrated = self.presentationInterfaceState.renderedPeer?.peer is TelegramChannel && message.id.peerId.namespace == Namespaces.Peer.CloudGroup
        if isMigrated {
            return false
        }
        return canEditMessage(context: self.context, limitsConfiguration: self.context.currentLimitsConfiguration.with { EngineConfiguration.Limits($0) }, message: message)
    }

    func rgPerformMessageDoubleTapAction(message: EngineRawMessage, actionRawValue: String) {
        guard self.isNodeLoaded, let action = RGSimpleSettings.MessageDoubleTapActionV2(rawValue: actionRawValue) else {
            return
        }
        let threadId = self.chatLocation.threadId
        switch action {
        case .disabled, .sendReaction, .showReactions:
            break
        case .reply:
            if let controllerInteraction = self.controllerInteraction, case .reply = controllerInteraction.canSetupReply(message) {
                controllerInteraction.setupReply(message.id)
            }
        case .repeatMessage:
            guard let peerId = self.chatLocation.peerId, message.id.namespace == Namespaces.Message.Cloud, canSendMessagesToChat(self.presentationInterfaceState), !message.isCopyProtected(), !self.presentationInterfaceState.copyProtectionEnabled else {
                return
            }
            // Local content-saving overrides cannot change the server's forwarding permission.
            if message.flags.contains(.CopyProtected) { return }
            if let channel = message.peers[message.id.peerId] as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) { return }
            if let group = message.peers[message.id.peerId] as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) { return }
            let sendRepeat = { [weak self] in
                guard let self else { return }
                rgSendRepeatForward(context: self.context, peerId: peerId, threadId: threadId, messageIds: [message.id], enqueued: { [weak self] in
                    self?.rgScrollAfterRepeat(peerId: peerId, threadId: threadId)
                })
            }
            // MARK: Regram — 1-on-1 private chat copy protection also blocks server-side forwarding when allowSavingProtectedContent is on.
            if message.id.peerId.namespace == Namespaces.Peer.CloudUser && RGSimpleSettings.shared.allowSavingProtectedContent {
                let _ = (self.context.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.CopyProtectionEnabled(id: message.id.peerId),
                    TelegramEngine.EngineData.Item.Peer.MyCopyProtectionEnabled(id: message.id.peerId)
                )
                |> deliverOnMainQueue).startStandalone(next: { copyProtectionEnabled, myCopyProtectionEnabled in
                    guard !copyProtectionEnabled && !myCopyProtectionEnabled else { return }
                    sendRepeat()
                })
            } else {
                sendRepeat()
            }
        case .repeatWithoutQuote:
            guard let peerId = self.chatLocation.peerId, canSendMessagesToChat(self.presentationInterfaceState), !self.presentationInterfaceState.copyProtectionEnabled, !message.isCopyProtected(), let items = rgRepeatCopyItems([message]) else {
                return
            }
            rgSendRepeatCopy(context: self.context, peerId: peerId, threadId: threadId, items: items, enqueued: { [weak self] in
                self?.rgScrollAfterRepeat(peerId: peerId, threadId: threadId)
            }, failed: { [weak self] in
                guard let self else { return }
                self.controllerInteraction?.displayUndo(.info(title: nil, text: self.presentationData.strings.Login_UnknownError, timeout: nil, customUndoText: nil))
            })
        case .translate:
            guard !message.rgTextContent.isEmpty, message.id.peerId.namespace != Namespaces.Peer.SecretChat else {
                return
            }
            let isCopyProtected = self.presentationInterfaceState.copyProtectionEnabled || message.isCopyProtected()
            if let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
                self.openTranslateScreen(
                    inputText: .rich(instantPage: rich.fullInstantPage ?? rich.instantPage),
                    canCopy: !isCopyProtected,
                    richMessageId: message.id,
                    sourceMessageId: message.id
                )
                return
            }
            self.controllerInteraction?.performTextSelectionAction(message, !isCopyProtected, NSAttributedString(string: message.text), message.textEntitiesAttribute?.entities, .translate)
        case .edit:
            guard self.rgCanEditMessage(message) else {
                return
            }
            if message.media.contains(where: { $0 is TelegramMediaTodo }) {
                self.interfaceInteraction?.editTodoMessage(message.id, nil, false)
            } else {
                self.interfaceInteraction?.setupEditMessage(message.id, { _ in })
            }
        }
    }
}
