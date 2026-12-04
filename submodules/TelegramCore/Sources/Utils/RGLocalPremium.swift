import Foundation
import Postbox
import SwiftSignalKit
import RGSimpleSettings

// MARK: Regram — local Premium
//
// Makes the app treat the accounts signed in on this device as Premium, so the client-side gates
// open. This is a read-time override on `Peer.isPremium`: nothing is sent to Telegram and no flag
// is written to the database, so switching it off restores the real state immediately. Anything the
// server enforces (sending premium stickers, setting an emoji status, raising real limits, …) still
// needs an actual subscription and will keep failing server-side.

private let rgLocalPremiumAccountPeerIds = Atomic<Set<PeerId>>(value: Set())

/// Registers an account as one of "mine". Called for every account context the app creates, so
/// every logged-in account — not just the active one — is covered.
public func rgRegisterLocalPremiumAccountPeerId(_ peerId: PeerId) {
    let _ = rgLocalPremiumAccountPeerIds.modify { peerIds in
        var peerIds = peerIds
        peerIds.insert(peerId)
        return peerIds
    }
}

/// Removes an account when it is logged out so another account in the same process no longer treats
/// its peer as local Premium or reads its cached local emoji status.
public func rgUnregisterLocalPremiumAccountPeerId(_ peerId: PeerId) {
    let _ = rgLocalPremiumAccountPeerIds.modify { peerIds in
        var peerIds = peerIds
        peerIds.remove(peerId)
        return peerIds
    }
    let _ = rgLocalEmojiStatusCache.modify { cache in
        var cache = cache
        cache.removeValue(forKey: peerId)
        return cache
    }
}

/// Whether `peerId` should read back as Premium because of the local switch. False for every peer
/// that is not one of the signed-in accounts, so other users keep their real status.
public func rgIsLocalPremiumPeerId(_ peerId: PeerId) -> Bool {
    // Checked in this order on purpose: `Peer.isPremium` runs for every peer the app renders, and
    // for all of them except the handful of account ids this bails out without touching settings.
    if !rgLocalPremiumAccountPeerIds.with({ peerIds in peerIds.contains(peerId) }) {
        return false
    }
    return RGSimpleSettings.shared.localPremium
}

// MARK: Emoji status
//
// The server silently drops `account.updateEmojiStatus` for an account that is not really Premium
// and then pushes the empty status back (as a `updateUserEmojiStatus` update or with the next user
// fetch), which is what wipes the pick a moment after it is made. So the chosen status is kept here
// and `TelegramUser.emojiStatus` reads it back — the database keeps holding whatever the server
// says, and turning the switch off restores it.

private enum RGLocalEmojiStatusEntry {
    case absent
    case present(PeerEmojiStatus)
}

/// Decoded mirror of the stored JSON, so reading the status does not parse on every access.
private let rgLocalEmojiStatusCache = Atomic<[PeerId: RGLocalEmojiStatusEntry]>(value: [:])

// MARK: Regram — reactive signal so ChatList, Profile/Settings, and AccountContext refresh immediately when local Premium or its emoji status changes.
public func rgLocalPremiumStateSignal() -> Signal<Int, NoError> {
    return Signal { subscriber in
        let revision = Atomic<Int>(value: 0)
        subscriber.putNext(0)
        let observer = NotificationCenter.default.addObserver(forName: RGSimpleSettings.localPremiumDidChange, object: nil, queue: nil) { _ in
            let _ = rgLocalEmojiStatusCache.modify { _ in [:] }
            let next = revision.modify { $0 + 1 }
            subscriber.putNext(next)
        }
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

// MARK: Regram — hook for RGLocalGifts to keep saved local appearance emojiStatus synced without introducing a module dependency cycle.
private let rgEmojiStatusSyncHandlerLock = NSLock()
private var rgEmojiStatusSyncHandler: ((String, PeerEmojiStatus?) -> Void)?

public func rgSetEmojiStatusSyncHandler(_ handler: @escaping (String, PeerEmojiStatus?) -> Void) {
    rgEmojiStatusSyncHandlerLock.lock()
    rgEmojiStatusSyncHandler = handler
    rgEmojiStatusSyncHandlerLock.unlock()
}

public func rgNotifyAccountEmojiStatusUpdated(accountKey: String, status: PeerEmojiStatus?) {
    rgEmojiStatusSyncHandlerLock.lock()
    let handler = rgEmojiStatusSyncHandler
    rgEmojiStatusSyncHandlerLock.unlock()
    handler?(accountKey, status)
}

private func rgLocalEmojiStatusKey(_ peerId: PeerId) -> String {
    return "\(peerId.toInt64())"
}

private func rgSetCachedLocalEmojiStatus(peerId: PeerId, entry: RGLocalEmojiStatusEntry) {
    let _ = rgLocalEmojiStatusCache.modify { cache in
        var cache = cache
        cache[peerId] = entry
        return cache
    }
}

/// Remembers the status the user just picked. Does nothing unless local Premium is on and `peerId`
/// is one of the signed-in accounts, so a real Premium account is never pinned to a stale value.
public func rgStoreLocalPremiumEmojiStatus(peerId: PeerId, status: PeerEmojiStatus?) {
    if !rgIsLocalPremiumPeerId(peerId) {
        return
    }

    let key = rgLocalEmojiStatusKey(peerId)
    if let status, let data = try? JSONEncoder().encode(status), let encoded = String(data: data, encoding: .utf8) {
        RGSimpleSettings.shared.localPremiumEmojiStatus[key] = encoded
        rgSetCachedLocalEmojiStatus(peerId: peerId, entry: .present(status))
    } else {
        // Cleared by the user, or not encodable — drop the override and let the real status show.
        RGSimpleSettings.shared.localPremiumEmojiStatus.removeValue(forKey: key)
        rgSetCachedLocalEmojiStatus(peerId: peerId, entry: .absent)
    }
    NotificationCenter.default.post(name: RGSimpleSettings.localPremiumDidChange, object: nil)
}

/// The status kept for `peerId`, or nil when there is none, it has expired, or the switch is off.
public func rgLocalPremiumEmojiStatus(peerId: PeerId) -> PeerEmojiStatus? {
    if !rgIsLocalPremiumPeerId(peerId) {
        return nil
    }

    let entry: RGLocalEmojiStatusEntry
    if let cached = rgLocalEmojiStatusCache.with({ cache in cache[peerId] }) {
        entry = cached
    } else {
        if let encoded = RGSimpleSettings.shared.localPremiumEmojiStatus[rgLocalEmojiStatusKey(peerId)],
           let data = encoded.data(using: .utf8),
           let status = try? JSONDecoder().decode(PeerEmojiStatus.self, from: data) {
            entry = .present(status)
        } else {
            entry = .absent
        }
        rgSetCachedLocalEmojiStatus(peerId: peerId, entry: entry)
    }

    guard case let .present(status) = entry else {
        return nil
    }
    if let expirationDate = status.expirationDate, expirationDate <= Int32(Date().timeIntervalSince1970) {
        return nil
    }
    return status
}

// MARK: Real Premium
//
// `Peer.isPremium` reads local Premium back as Premium, which is right for the client-side gates it
// exists to open, and wrong for anything the server decides on the real subscription: News
// (`news_feed = premium`) answers `PREMIUM_ACCOUNT_REQUIRED` to a local-only Premium account, so
// gating its tab on `isPremium` showed a News tab that could never load.

public extension TelegramUser {
    /// The Premium flag the server sent for this user, ignoring local Premium.
    var rgIsRealPremium: Bool {
        return self.flags.contains(.isPremium)
    }
}

public extension EnginePeer {
    /// The Premium flag the server sent for this peer, ignoring local Premium.
    var rgIsRealPremium: Bool {
        if case let .user(user) = self {
            return user.rgIsRealPremium
        }
        return false
    }
}
