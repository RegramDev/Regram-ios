// MARK: Regram — force-forward messages from copy-protected chats by materializing media locally and re-sending as fresh messages.
import Foundation
import UIKit
import Postbox
import TelegramCore
import AccountContext
import SwiftSignalKit
import Display
import TelegramPresentationData
import PresentationDataUtils
import TextFormat
import UndoUI
import ChatInterfaceState
import RGSimpleSettings
import RGStrings

private struct RGForceForwardTarget {
    let peerId: EnginePeer.Id
    let threadId: Int64?
    let displayPeer: EnginePeer?
}

private enum RGForceForwardMediaKind {
    case none
    case image(TelegramMediaImage)
    case file(TelegramMediaFile)
    case passthrough(Media)
}

private struct RGForceForwardItem {
    let message: Message
    let mediaKind: RGForceForwardMediaKind
}

enum RGSelectedForwardRoute: Equatable {
    case normal
    case forceForward
    case blocked
}

func rgMessageRequiresForceForward(
    message: Message,
    peer: Peer?,
    cachedPeerData: CachedPeerData?
) -> Bool {
    if message.id.peerId.namespace == Namespaces.Peer.SecretChat || message.containsSecretMedia {
        return false
    }
    if message.flags.contains(.CopyProtected) {
        return true
    }
    if let channel = peer as? TelegramChannel, channel.flags.contains(.copyProtectionEnabled) {
        return true
    }
    if let group = peer as? TelegramGroup, group.flags.contains(.copyProtectionEnabled) {
        return true
    }
    if let cachedUserData = cachedPeerData as? CachedUserData,
       cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled) {
        return true
    }
    return false
}

func rgResolveSelectedForwardRoute(
    messages: [Message],
    peerForId: (PeerId) -> Peer?,
    cachedPeerDataForId: (PeerId) -> CachedPeerData?
) -> RGSelectedForwardRoute {
    var requiresForceForward = false
    for message in messages {
        if message.id.peerId.namespace == Namespaces.Peer.SecretChat || message.containsSecretMedia {
            return .blocked
        }
        if !requiresForceForward {
            let peer = peerForId(message.id.peerId) ?? message.peers[message.id.peerId]
            let cachedData = cachedPeerDataForId(message.id.peerId)
            if rgMessageRequiresForceForward(message: message, peer: peer, cachedPeerData: cachedData) {
                requiresForceForward = true
            }
        }
    }
    return requiresForceForward ? .forceForward : .normal
}

private func rgFilterForceForwardableMessages(_ messages: [Message]) -> [RGForceForwardItem] {
    var items: [RGForceForwardItem] = []
    for message in messages {
        // Never bypass secret chats or secret / self-destructing media timers.
        if message.id.peerId.namespace == Namespaces.Peer.SecretChat {
            continue
        }
        if message.containsSecretMedia || message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) {
            continue
        }
        if message.flags.isSending || message.flags.contains(.Failed) {
            continue
        }
        if message.media.contains(where: { $0 is TelegramMediaAction || $0 is TelegramMediaExpiredContent }) {
            continue
        }

        var selectedKind: RGForceForwardMediaKind = .none
        for media in message.media {
            if media is TelegramMediaWebpage {
                continue
            } else if let image = media as? TelegramMediaImage {
                selectedKind = .image(image)
                break
            } else if let file = media as? TelegramMediaFile {
                selectedKind = .file(file)
                break
            } else if media is TelegramMediaMap || media is TelegramMediaContact {
                selectedKind = .passthrough(media)
                break
            }
        }

        if case .none = selectedKind, message.text.isEmpty {
            continue
        }

        items.append(RGForceForwardItem(message: message, mediaKind: selectedKind))
    }
    return items
}

private func rgEnsureResourceCompleted(
    mediaBox: MediaBox,
    peerId: PeerId,
    mediaReference: AnyMediaReference,
    resource: MediaResource,
    contentType: MediaResourceUserContentType,
    timeoutSeconds: Double
) -> Signal<Bool, NoError> {
    if mediaBox.completedResourcePath(resource) != nil {
        return .single(true)
    }
    return Signal<Bool, NoError> { subscriber in
        let fetch = fetchedMediaResource(
            mediaBox: mediaBox,
            userLocation: .peer(peerId),
            userContentType: contentType,
            reference: mediaReference.resourceReference(resource)
        ).start(error: { _ in
            subscriber.putNext(false)
            subscriber.putCompletion()
        })
        let data = mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false)).start(next: { next in
            if next.complete {
                subscriber.putNext(true)
                subscriber.putCompletion()
            }
        })
        return ActionDisposable {
            fetch.dispose()
            data.dispose()
        }
    }
    |> take(1)
    |> timeout(timeoutSeconds, queue: Queue.concurrentDefaultQueue(), alternate: .single(false))
}

private func rgMaterializeLocalMedia(
    mediaBox: MediaBox,
    item: RGForceForwardItem
) -> Signal<(RGForceForwardItem, AnyMediaReference?), NoError> {
    switch item.mediaKind {
    case .none:
        return .single((item, nil))
    case let .passthrough(media):
        return .single((item, .standalone(media: media)))
    case let .image(image):
        guard let rep = largestImageRepresentation(image.representations) else {
            return .single((item, nil))
        }
        let sourceRef = AnyMediaReference.message(message: MessageReference(item.message), media: image)
        return rgEnsureResourceCompleted(
            mediaBox: mediaBox,
            peerId: item.message.id.peerId,
            mediaReference: sourceRef,
            resource: rep.resource,
            contentType: .image,
            timeoutSeconds: 60.0
        )
        |> map { completed -> (RGForceForwardItem, AnyMediaReference?) in
            guard completed, let sourcePath = mediaBox.completedResourcePath(rep.resource) else {
                return (item, nil)
            }
            let fileSize = rep.resource.size ?? ((try? FileManager.default.attributesOfItem(atPath: sourcePath)[.size] as? NSNumber)?.int64Value)
            let localResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: fileSize)
            mediaBox.copyResourceData(from: rep.resource.id, to: localResource.id, synchronous: true)
            guard mediaBox.completedResourcePath(localResource) != nil else {
                return (item, nil)
            }
            let localRep = TelegramMediaImageRepresentation(
                dimensions: rep.dimensions,
                resource: localResource,
                progressiveSizes: [],
                immediateThumbnailData: nil,
                hasVideo: false,
                isPersonal: false
            )
            let localImage = TelegramMediaImage(
                imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64.random(in: Int64.min ... Int64.max)),
                representations: [localRep],
                immediateThumbnailData: image.immediateThumbnailData,
                reference: nil,
                partialReference: nil,
                flags: []
            )
            return (item, .standalone(media: localImage))
        }
    case let .file(file):
        let sourceRef = AnyMediaReference.message(message: MessageReference(item.message), media: file)
        return rgEnsureResourceCompleted(
            mediaBox: mediaBox,
            peerId: item.message.id.peerId,
            mediaReference: sourceRef,
            resource: file.resource,
            contentType: MediaResourceUserContentType(file: file),
            timeoutSeconds: 120.0
        )
        |> map { completed -> (RGForceForwardItem, AnyMediaReference?) in
            guard completed, let sourcePath = mediaBox.completedResourcePath(file.resource) else {
                return (item, nil)
            }
            let fileSize = file.size ?? file.resource.size ?? ((try? FileManager.default.attributesOfItem(atPath: sourcePath)[.size] as? NSNumber)?.int64Value)
            let localResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: fileSize)
            mediaBox.copyResourceData(from: file.resource.id, to: localResource.id, synchronous: true)
            guard mediaBox.completedResourcePath(localResource) != nil else {
                return (item, nil)
            }

            var localPreviews: [TelegramMediaImageRepresentation] = []
            for preview in file.previewRepresentations {
                if mediaBox.completedResourcePath(preview.resource) != nil {
                    let previewLocal = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: preview.resource.size)
                    mediaBox.copyResourceData(from: preview.resource.id, to: previewLocal.id, synchronous: true)
                    if mediaBox.completedResourcePath(previewLocal) != nil {
                        localPreviews.append(TelegramMediaImageRepresentation(
                            dimensions: preview.dimensions,
                            resource: previewLocal,
                            progressiveSizes: [],
                            immediateThumbnailData: nil,
                            hasVideo: false,
                            isPersonal: false
                        ))
                    }
                }
            }

            let sanitizedAttributes: [TelegramMediaFileAttribute] = file.attributes.compactMap { attribute in
                switch attribute {
                case .HasLinkedStickers:
                    return nil
                case let .Sticker(displayText, _, maskData):
                    return .Sticker(displayText: displayText, packReference: nil, maskData: maskData)
                default:
                    return attribute
                }
            }

            let localFile = TelegramMediaFile(
                fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)),
                partialReference: nil,
                resource: localResource,
                previewRepresentations: localPreviews,
                videoThumbnails: [],
                immediateThumbnailData: file.immediateThumbnailData,
                mimeType: file.mimeType,
                size: fileSize,
                attributes: sanitizedAttributes,
                alternativeRepresentations: []
            )
            return (item, .standalone(media: localFile))
        }
    }
}

private func rgBuildForceForwardEnqueueMessages(
    materialized: [(RGForceForwardItem, AnyMediaReference?)],
    commentText: NSAttributedString,
    threadId: Int64?
) -> (messages: [EnqueueMessage], skippedMediaCount: Int) {
    var result: [EnqueueMessage] = []
    var skippedMediaCount = 0

    if commentText.length > 0 {
        let inputText = convertMarkdownToAttributes(commentText)
        for text in breakChatInputText(trimChatInputText(inputText)) {
            if text.length != 0 {
                var attributes: [EngineMessage.Attribute] = []
                let entities = generateTextEntities(text.string, enabledTypes: .all, currentEntities: generateChatInputTextEntities(text))
                if !entities.isEmpty {
                    attributes.append(TextEntitiesMessageAttribute(entities: entities))
                }
                result.append(.message(
                    text: text.string,
                    attributes: attributes,
                    inlineStickers: [:],
                    mediaReference: nil,
                    threadId: threadId,
                    replyToMessageId: nil,
                    replyToStoryId: nil,
                    localGroupingKey: nil,
                    correlationId: nil,
                    bubbleUpEmojiOrStickersets: []
                ))
            }
        }
    }

    var groupingKeyMap: [Int64: Int64] = [:]
    var groupingCount: [Int64: Int] = [:]
    for (item, mediaRef) in materialized {
        if let key = item.message.groupingKey, mediaRef != nil {
            groupingCount[key, default: 0] += 1
        }
    }

    for (item, mediaRef) in materialized {
        switch item.mediaKind {
        case .image, .file:
            if mediaRef == nil {
                skippedMediaCount += 1
                if item.message.text.isEmpty {
                    continue
                }
            }
        case .none, .passthrough:
            break
        }

        var attributes: [EngineMessage.Attribute] = []
        if let entities = (item.message.attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities, !entities.isEmpty {
            attributes.append(TextEntitiesMessageAttribute(entities: entities))
        }
        if mediaRef != nil, let spoiler = item.message.attributes.first(where: { $0 is MediaSpoilerMessageAttribute }) {
            attributes.append(spoiler)
        }
        if mediaRef != nil, let invertMedia = item.message.attributes.first(where: { $0 is InvertMediaMessageAttribute }) {
            attributes.append(invertMedia)
        }

        var inlineStickers: [EngineMedia.Id: EngineRawMedia] = [:]
        for (mediaId, media) in item.message.associatedMedia {
            if media is TelegramMediaFile {
                inlineStickers[mediaId] = media
            }
        }

        var localGroupingKey: Int64? = nil
        if mediaRef != nil, let sourceKey = item.message.groupingKey, (groupingCount[sourceKey] ?? 0) > 1 {
            if let existing = groupingKeyMap[sourceKey] {
                localGroupingKey = existing
            } else {
                let generated = Int64.random(in: Int64.min ... Int64.max)
                groupingKeyMap[sourceKey] = generated
                localGroupingKey = generated
            }
        }

        result.append(.message(
            text: item.message.text,
            attributes: attributes,
            inlineStickers: inlineStickers,
            mediaReference: mediaRef,
            threadId: threadId,
            replyToMessageId: nil,
            replyToStoryId: nil,
            localGroupingKey: localGroupingKey,
            correlationId: nil,
            bubbleUpEmojiOrStickersets: []
        ))
    }

    return (result, skippedMediaCount)
}

extension ChatControllerImpl {
    func rgRouteSelectedForward(
        messageIds: [EngineMessage.Id],
        directToSavedMessages: Bool,
        fallback: @escaping () -> Void
    ) {
        guard RGSimpleSettings.shared.allowSavingProtectedContent, !messageIds.isEmpty else {
            fallback()
            return
        }
        let _ = (self.context.account.postbox.transaction { transaction -> RGSelectedForwardRoute in
            let messages = messageIds.compactMap { transaction.getMessage($0) }
            return rgResolveSelectedForwardRoute(
                messages: messages,
                peerForId: { transaction.getPeer($0) },
                cachedPeerDataForId: { transaction.getPeerCachedData(peerId: $0) }
            )
        }
        |> deliverOnMainQueue).startStandalone(next: { [weak self] route in
            guard let self else { return }
            switch route {
            case .normal:
                fallback()
            case .forceForward:
                self.rgForceForwardMessages(messageIds: messageIds, directToSavedMessages: directToSavedMessages, resetSelection: true)
            case .blocked:
                break
            }
        })
    }

    func rgForceForwardMessages(
        messageIds: [EngineMessage.Id],
        directToSavedMessages: Bool = false,
        resetSelection: Bool = false
    ) {
        guard !messageIds.isEmpty else { return }
        let _ = (self.context.account.postbox.transaction { transaction -> [Message] in
            return messageIds.compactMap { transaction.getMessage($0) }.sorted { $0.id < $1.id }
        }
        |> deliverOnMainQueue).startStandalone(next: { [weak self] messages in
            guard let self else { return }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let lang = presentationData.strings.rgLanguageCode
            let items = rgFilterForceForwardableMessages(messages)
            guard !items.isEmpty else {
                self.present(UndoOverlayController(
                    presentationData: presentationData,
                    content: .info(title: nil, text: "ForceForward.Unsupported".i18n(lang), timeout: nil, customUndoText: nil),
                    elevatedLayout: false,
                    animateInAsReplacement: true,
                    action: { _ in return false }
                ), in: .current)
                return
            }

            if directToSavedMessages {
                let target = RGForceForwardTarget(peerId: self.context.account.peerId, threadId: nil, displayPeer: nil)
                self.rgExecuteForceForward(items: items, targets: [target], commentText: NSAttributedString(), silent: false, resetSelection: resetSelection)
                return
            }

            let filter: ChatListNodePeersFilter = [.onlyWriteable, .excludeDisabled, .doNotSearchMessages, .displaySearchPeerDetails, .displayChatListRows]
            let controller = self.context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(
                context: self.context,
                forceHideNames: true,
                updatedPresentationData: self.updatedPresentationData,
                filter: filter,
                hasFilters: true,
                title: "ContextMenu.ForceForward".i18n(lang),
                attemptSelection: { [weak self] _, _, _ in
                    guard let self else { return }
                    let current = self.context.sharedContext.currentPresentationData.with { $0 }
                    self.present(textAlertController(
                        context: self.context,
                        updatedPresentationData: self.updatedPresentationData,
                        title: nil,
                        text: current.strings.Forward_ErrorDisabledForChat,
                        actions: [TextAlertAction(type: .defaultAction, title: current.strings.Common_OK, action: {})]
                    ), in: .window(.root))
                },
                multipleSelection: true,
                forwardedMessageIds: [],
                selectForumThreads: true
            ))

            controller.multiplePeersSelected = { [weak self, weak controller] peers, peerMap, messageText, mode, _, _ in
                guard let self else { return }
                controller?.dismiss()
                let targets = peers.map { peer -> RGForceForwardTarget in
                    let displayPeer: EnginePeer
                    if case let .secretChat(secretPeer) = peer, let regular = peerMap[secretPeer.regularPeerId] {
                        displayPeer = regular
                    } else {
                        displayPeer = peer
                    }
                    return RGForceForwardTarget(peerId: peer.id, threadId: nil, displayPeer: displayPeer)
                }
                let isSilent = (mode == .silent)
                self.rgExecuteForceForward(items: items, targets: targets, commentText: messageText, silent: isSilent, resetSelection: resetSelection)
            }

            controller.peerSelected = { [weak self, weak controller] peer, threadId in
                guard let self else { return }
                controller?.dismiss()
                let target = RGForceForwardTarget(peerId: peer.id, threadId: threadId, displayPeer: peer)
                self.rgExecuteForceForward(items: items, targets: [target], commentText: NSAttributedString(), silent: false, resetSelection: resetSelection)
            }

            self.chatDisplayNode.dismissInput()
            let navigationController = (self.parentController?.navigationController as? NavigationController) ?? self.effectiveNavigationController
            navigationController?.pushViewController(controller)
        })
    }

    private func rgExecuteForceForward(
        items: [RGForceForwardItem],
        targets: [RGForceForwardTarget],
        commentText: NSAttributedString,
        silent: Bool,
        resetSelection: Bool
    ) {
        guard !items.isEmpty, !targets.isEmpty else { return }
        if resetSelection {
            self.updateChatPresentationInterfaceState(animated: false, interactive: true, {
                $0.updatedInterfaceState({ $0.withoutSelectionState() }).updatedSearch(nil)
            })
        }

        let mediaBox = self.context.account.postbox.mediaBox
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let lang = presentationData.strings.rgLanguageCode

        let needsDownload = items.contains { item in
            switch item.mediaKind {
            case let .image(image):
                guard let rep = largestImageRepresentation(image.representations) else { return false }
                return mediaBox.completedResourcePath(rep.resource) == nil
            case let .file(file):
                return mediaBox.completedResourcePath(file.resource) == nil
            case .none, .passthrough:
                return false
            }
        }

        if needsDownload {
            self.present(UndoOverlayController(
                presentationData: presentationData,
                content: .info(title: nil, text: "ForceForward.Preparing".i18n(lang), timeout: nil, customUndoText: nil),
                elevatedLayout: false,
                animateInAsReplacement: true,
                action: { _ in return false }
            ), in: .current)
        }

        let materializeSignals = items.map { item in
            return rgMaterializeLocalMedia(mediaBox: mediaBox, item: item)
            |> runOn(Queue.concurrentDefaultQueue())
        }

        let _ = (combineLatest(materializeSignals)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] materialized in
            guard let self else { return }
            let currentPresentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let currentLang = currentPresentationData.strings.rgLanguageCode

            var totalSent = 0
            var anySkippedMedia = false

            for target in targets {
                let built = rgBuildForceForwardEnqueueMessages(
                    materialized: materialized,
                    commentText: commentText,
                    threadId: target.threadId
                )
                if built.skippedMediaCount > 0 {
                    anySkippedMedia = true
                }
                guard !built.messages.isEmpty else { continue }
                let peerMessages: [EnqueueMessage]
                if silent {
                    peerMessages = self.transformEnqueueMessages(built.messages, silentPosting: true)
                } else {
                    peerMessages = built.messages
                }
                totalSent += peerMessages.count
                let _ = enqueueMessages(account: self.context.account, peerId: target.peerId, messages: peerMessages).startStandalone()
            }

            guard totalSent > 0 else {
                self.present(UndoOverlayController(
                    presentationData: currentPresentationData,
                    content: .info(title: nil, text: "ForceForward.Failed".i18n(currentLang), timeout: nil, customUndoText: nil),
                    elevatedLayout: false,
                    animateInAsReplacement: true,
                    action: { _ in return false }
                ), in: .current)
                return
            }

            let isSavedMessages = targets.count == 1 && targets[0].peerId == self.context.account.peerId
            let toastText: String
            if anySkippedMedia {
                toastText = "ForceForward.DonePartial".i18n(currentLang)
            } else if isSavedMessages {
                toastText = "ForceForward.DoneSaved".i18n(currentLang)
            } else {
                toastText = "ForceForward.Done".i18n(currentLang)
            }

            self.present(UndoOverlayController(
                presentationData: currentPresentationData,
                content: .forward(savedMessages: isSavedMessages, text: toastText),
                elevatedLayout: false,
                animateInAsReplacement: true,
                action: { [weak self] action in
                    if isSavedMessages, let self, action == .info {
                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
                        |> deliverOnMainQueue).start(next: { [weak self] peer in
                            guard let self, let peer, let navigationController = self.effectiveNavigationController else { return }
                            self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(
                                navigationController: navigationController,
                                context: self.context,
                                chatLocation: .peer(peer),
                                forceOpenChat: true
                            ))
                        })
                    }
                    return false
                }
            ), in: .current)
        })
    }
}
