import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PremiumUI
import GiftViewScreen
import ProfileLevelInfoScreen
import ProfileModel
import PeerWalletScreen
import WalletSendScreen
import WalletContext // MARK: Regram
import UndoUI // MARK: Regram
import RGLocalGifts // MARK: Regram
import RGSimpleSettings // MARK: Regram
import RGCommonGroupMessagesUI // MARK: Regram
import RGJoinedChatFolderPicker // MARK: Regram

/// The header's taps (report I §6): the level badge's sheet, the name badge's Premium intro (an emoji status's with its
/// pack) and a collectible status's gift. Ported from today's header actions, `displayPremiumIntro` and
/// `openUniqueGift`.
final class ProfileHeaderTapHandler: ProfileActionHandler {
    private let environment: ProfileActionEnvironment
    /// Today's 1 s debounce on the Premium intro.
    private var lastPremiumIntroTimestamp: Double?

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .openHiddenStatusIntro:
            self.openHiddenStatusIntro()
        case .openWallet:
            var sourceView: UIView?
            if case let .row(_, view) = source {
                sourceView = view
            }
            self.openWallet(sourceView: sourceView)
        case .openLevelInfo:
            self.openLevelInfo()
        case let .openPremiumIntro(emojiStatusFileId, overPhoto):
            var sourceView: UIView?
            if case let .row(_, view) = source {
                sourceView = view
            }
            self.openPremiumIntro(emojiStatusFileId: emojiStatusFileId, overPhoto: overPhoto, sourceView: sourceView)
        case let .openUniqueGift(slug):
            self.openUniqueGift(slug: slug)
        case .rgCommonGroupMessages: // MARK: Regram
            if let peer = self.environment.data?.peer, peer.id.namespace == Namespaces.Peer.CloudUser, peer.id != self.environment.context.account.peerId,
               let page = rgCommonGroupMessagesController(context: self.environment.context, author: peer) {
                self.environment.push(page)
            }
        case .rgAddToFolder: // MARK: Regram
            if let chatPeer = self.environment.data?.peer {
                rgPresentChatFolderPicker(context: self.environment.context, peerId: chatPeer.id, present: { [weak environment = self.environment] controller in
                    environment?.viewController?.present(controller, in: .window(.root))
                })
            }
        default:
            return false
        }
        return true
    }

    /// "when?": today's last-seen Premium explainer (`makePremiumPrivacyControllerController(.presence)`).
    private func openHiddenStatusIntro() {
        let environment = self.environment
        guard let peer = environment.userPeer else {
            return
        }
        environment.push(environment.context.sharedContext.makePremiumPrivacyControllerController(context: environment.context, subject: .presence, peerId: peer.id))
    }

    /// Balance: the user's wallet, animating in from the pill; own profile opens WalletScreen (today's PeerInfoScreen:1731-1738), others open Send.
    private func openWallet(sourceView: UIView?) {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.userPeer else {
            return
        }
        let card = (environment.data?.cachedData as? CachedUserData)?.walletCard
        let screen = PeerWalletScreen(context: context, updatedPresentationData: environment.updatedPresentationData, peer: peer, card: card, sourceView: sourceView, sendMoney: { [weak environment] peerWalletScreen in
            guard let environment else {
                return
            }
            // MARK: Regram — own profile balance pill opens the user's wallet, not WalletSendScreen(peer: self).
            if peer.id == context.account.peerId {
                guard context.walletContext != nil else {
                    environment.present(UndoOverlayController(presentationData: environment.presentationData, content: .info(title: nil, text: environment.presentationData.strings.Wallet_Unavailable, timeout: nil, customUndoText: nil), action: { _ in return false }), in: .window(.root))
                    return
                }
                if WalletConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isAvailable {
                    peerWalletScreen.openScreen(context.sharedContext.makeWalletScreen(context: context))
                    return
                }
                let _ = (context.engine.accountData.refreshedAppConfiguration()
                |> map(Optional.init)
                |> timeout(5.0, queue: Queue.mainQueue(), alternate: .single(nil))
                |> deliverOnMainQueue).start(next: { [weak environment, weak peerWalletScreen] appConfiguration in
                    guard let environment else {
                        return
                    }
                    if let appConfiguration, WalletConfiguration.with(appConfiguration: appConfiguration).isAvailable, context.walletContext != nil {
                        let _ = context.currentAppConfiguration.swap(appConfiguration)
                        let walletScreen = context.sharedContext.makeWalletScreen(context: context)
                        if let peerWalletScreen {
                            peerWalletScreen.openScreen(walletScreen)
                        } else {
                            environment.push(walletScreen)
                        }
                    } else {
                        environment.present(UndoOverlayController(presentationData: environment.presentationData, content: .info(title: nil, text: environment.presentationData.strings.Wallet_Unavailable, timeout: nil, customUndoText: nil), action: { _ in return false }), in: .window(.root))
                    }
                })
                return
            }
            guard let walletContext = context.walletContext else {
                return
            }
            let sendController = WalletSendScreen(context: context, updatedPresentationData: environment.updatedPresentationData, useDefaultAccent: false, peer: peer, walletContext: walletContext, allowOpenRecipientChat: false, completed: { [weak environment] in
                guard let navigationController = environment?.navigationController else {
                    return
                }
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .default, useExisting: true, completion: { chatController in
                    chatController.scrollToEndOfHistory()
                }))
            })
            sendController.navigationPresentation = .modal
            peerWalletScreen.openScreen(sendController)
        })
        environment.push(screen)
    }

    private func openLevelInfo() {
        let environment = self.environment
        guard let peer = environment.userPeer, let cachedUserData = environment.data?.cachedData as? CachedUserData, let starRating = cachedUserData.starRating else {
            return
        }
        environment.push(ProfileLevelInfoScreen(context: environment.context, peer: peer, starRating: starRating, pendingStarRating: cachedUserData.pendingStarRating, customTheme: environment.presentationData.theme))
    }

    /// The Premium intro, from the emoji status the header shows (with its pack, resolved first) or the Premium badge.
    private func openPremiumIntro(emojiStatusFileId: Int64?, overPhoto: Bool, sourceView: UIView?) {
        let environment = self.environment
        let context = environment.context
        guard let peer = environment.userPeer else {
            return
        }
        let now = CACurrentMediaTime()
        if let lastPremiumIntroTimestamp, now < lastPremiumIntroTimestamp + 1.0 {
            return
        }
        self.lastPremiumIntroTimestamp = now
        guard !PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isPremiumDisabled else {
            return
        }

        let premiumSource: Signal<PremiumSource, NoError>
        if let fileId = emojiStatusFileId {
            premiumSource = context.engine.stickers.resolveInlineStickers(fileIds: [fileId])
            |> mapToSignal { files -> Signal<(TelegramMediaFile, LoadedStickerPack)?, NoError> in
                guard let file = files[fileId] else {
                    return .single(nil)
                }
                return context.engine.stickers.customEmojiPack(file: file)
                |> map { pack -> (TelegramMediaFile, LoadedStickerPack)? in
                    if let pack, case let .result(_, items, _) = pack {
                        return items.first.flatMap { ($0.file._parse(), pack) }
                    }
                    return nil
                }
            }
            |> take(1)
            |> map { fileAndPack -> PremiumSource in
                return .emojiStatus(peer.id, fileId, fileAndPack?.0, fileAndPack?.1)
            }
        } else {
            premiumSource = .single(.profile(peer.id))
        }
        let _ = (premiumSource
        |> deliverOnMainQueue).startStandalone(next: { [weak environment] source in
            guard let environment, let controller = environment.controller else {
                return
            }
            let introController = PremiumIntroScreen(context: context, source: source)
            introController.sourceView = sourceView
            introController.containerView = controller.navigationController?.view
            introController.animationColor = overPhoto ? .white : environment.presentationData.theme.list.itemAccentColor
            environment.push(introController)
        })
    }

    /// The gift from the profile's gifts, else its t.me/nft page.
    private func openUniqueGift(slug: String) {
        let environment = self.environment
        let context = environment.context
        guard let peerId = environment.peerId(for: .user) else {
            return
        }
        if let profileGifts = environment.data?.profileGiftsContext, let state = profileGifts.currentState {
            for gift in state.gifts {
                guard case let .unique(uniqueGift) = gift.gift, !slug.isEmpty, uniqueGift.slug == slug else {
                    continue
                }
                let giftController = GiftViewScreen(
                    context: context,
                    subject: .profileGift(peerId, gift),
                    profileGiftsContext: profileGifts,
                    updateSavedToProfile: { [weak profileGifts] reference, added in
                        profileGifts?.updateStarGiftAddedToProfile(reference: reference, added: added)
                    },
                    convertToStars: { [weak profileGifts] reference in
                        profileGifts?.convertStarGift(reference: reference)
                    },
                    dropOriginalDetails: { [weak profileGifts] reference in
                        return profileGifts?.dropOriginalDetails(reference: reference) ?? .complete()
                    },
                    transferGift: { [weak profileGifts] prepaid, reference, peerId in
                        return profileGifts?.transferStarGift(prepaid: prepaid, reference: reference, peerId: peerId) ?? .complete()
                    },
                    upgradeGift: { [weak profileGifts] formId, reference, keepOriginalInfo in
                        return profileGifts?.upgradeStarGift(formId: formId, reference: reference, keepOriginalInfo: keepOriginalInfo) ?? .never()
                    },
                    buyGift: { [weak profileGifts] slug, peerId, price, hideName, text, entities in
                        return profileGifts?.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities) ?? .never()
                    },
                    shareStory: { [weak environment] uniqueGift in
                        // The screen presenting: the profile, or another host (Settings v2).
                        guard let environment, let controller = environment.viewController else {
                            return
                        }
                        Queue.mainQueue().after(0.15) {
                            controller.push(context.sharedContext.makeStorySharingScreen(context: context, subject: .gift(uniqueGift), parentController: controller))
                        }
                    }
                )
                environment.push(giftController)
                return
            }
        }
        // MARK: Regram — open local collectible gifts directly instead of navigating to a broken https://t.me/nft/ URL.
        if slug.isEmpty {
            if peerId == context.account.peerId, rgLocalGiftsEnabled(context: context),
               case let .starGift(giftId, _, _, _, _, _, _, _, _) = (environment.data?.savedMessagesPeer ?? environment.data?.peer)?.emojiStatus?.content {
                let state = RGLocalGiftsStore.shared.state(account: rgLocalGiftsAccount(context))
                for purchase in state.purchases {
                    if let gift = rgLocalGift(context: context, purchase: purchase), case let .unique(uniqueGift) = gift, uniqueGift.id == giftId {
                        let profileGift = rgLocalProfileGift(gift: gift, purchase: purchase)
                        let giftController = GiftViewScreen(
                            context: context,
                            subject: .profileGift(peerId, profileGift),
                            profileGiftsContext: environment.data?.profileGiftsContext,
                            shareStory: { [weak environment] uniqueGift in
                                guard let environment, let controller = environment.viewController else {
                                    return
                                }
                                Queue.mainQueue().after(0.15) {
                                    controller.push(context.sharedContext.makeStorySharingScreen(context: context, subject: .gift(uniqueGift), parentController: controller))
                                }
                            }
                        )
                        environment.push(giftController)
                        return
                    }
                }
            }
            return
        }
        context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://t.me/nft/\(slug)", forceExternal: false, presentationData: environment.presentationData, navigationController: environment.navigationController, dismissInput: { [weak environment] in
            environment?.viewController?.view.endEditing(true)
        })
    }
}
