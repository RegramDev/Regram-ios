import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import ProfileModel
import RGLocalGifts // MARK: Regram

/// The gifts on orbits around a peer's avatar (slice 8a, P §0, §1.1): its pinned collectibles, without the one it wears
/// as its emoji status, up to `stargifts_pinned_to_top_limit` (6), as its gifts context and its status change. Shared by
/// the profile (`ProfileScreen`) and Settings v2 (`SettingsScreen`); a move out of the profile's subscription.
func profileOrbitGiftsSignal(context: AccountContext, giftsContext: ProfileGiftsContext, peerId: EnginePeer.Id) -> Signal<[ProfileGiftOrbitsView.Gift], NoError> {
    let limit = (context.currentAppConfiguration.with({ $0 }).data?["stargifts_pinned_to_top_limit"] as? Double).map { Int($0) } ?? 6
    // The gift the peer wears as its emoji status leaves the orbits (a user's or a channel's, P §5 #6).
    // MARK: Regram — include local gift appearance and local collectible gifts in Profile v2 / Settings v2 orbits.
    let worn = combineLatest(
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)),
        rgLocalAppearanceState(context: context, peerId: peerId)
    )
    |> map { peer, localState -> Int64? in
        let displayedPeer = peer.map { rgLocalAppearancePeer(context: context, peer: $0, localState: localState) }
        if case let .starGift(id, _, _, _, _, _, _, _, _) = displayedPeer?.emojiStatus?.content {
            return id
        }
        return nil
    }
    |> distinctUntilChanged
    let giftsState = rgLocalGiftProfileState(context: context, peerId: peerId, profileGifts: giftsContext, canSelect: false)
    return combineLatest(queue: Queue.mainQueue(), giftsState, worn)
    |> map { state, wornId -> [ProfileGiftOrbitsView.Gift] in
        var details: [String: ProfileGiftOrbitsView.Gift] = [:]
        var candidates: [ProfileOrbitGiftCandidate] = []
        for item in state.gifts {
            guard case let .unique(gift) = item.gift else {
                candidates.append(ProfileOrbitGiftCandidate(id: "", isPinned: item.pinnedToTop, uniqueId: nil))
                continue
            }
            var model: TelegramMediaFile?
            var pattern: TelegramMediaFile?
            var color = UIColor.white
            for attribute in gift.attributes {
                switch attribute {
                case let .model(_, file, _, _):
                    model = file
                case let .pattern(_, file, _):
                    pattern = file
                case let .backdrop(_, _, innerColor, _, _, _, _):
                    color = UIColor(rgb: UInt32(bitPattern: innerColor))
                default:
                    break
                }
            }
            guard let model else {
                continue
            }
            let giftKey = gift.slug.isEmpty ? "rg-local-\(gift.id)" : gift.slug
            candidates.append(ProfileOrbitGiftCandidate(id: giftKey, isPinned: item.pinnedToTop, uniqueId: gift.id))
            details[giftKey] = ProfileGiftOrbitsView.Gift(id: giftKey, title: gift.title, number: gift.number, model: model, pattern: pattern, color: color)
        }
        return profileOrbitGifts(candidates, wornGiftId: wornId, limit: limit).compactMap { details[$0] }
    }
}
