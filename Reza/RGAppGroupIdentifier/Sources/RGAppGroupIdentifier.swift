import Foundation

public let FALLBACK_BASE_BUNDLE_ID: String = "app.regram.ios"

public func rgBaseBundleIdentifier() -> String {
    let baseBundleId: String
    if let bundleId: String = Bundle.main.bundleIdentifier, !bundleId.isEmpty {
        if Bundle.main.bundlePath.hasSuffix(".appex") {
            if let lastDotRange: Range<String.Index> = bundleId.range(of: ".", options: [.backwards]) {
                baseBundleId = String(bundleId[..<lastDotRange.lowerBound])
            } else {
                baseBundleId = FALLBACK_BASE_BUNDLE_ID
            }
        } else {
            baseBundleId = bundleId
        }
    } else {
        baseBundleId = FALLBACK_BASE_BUNDLE_ID
    }
    return baseBundleId
}

// MARK: Regram
/// Entitlement keys this build gates a system call on.
public enum RGEntitlement {
    /// Required by every `INPreferences` / `INInteraction` entry point.
    public static let siri = "com.apple.developer.siri"
    /// Required for a notification service extension to drop a notification instead of merely
    /// rewriting it. Approval-only from Apple, so a re-signed build never has it — without it,
    /// handing the system empty content yields a blank banner rather than no banner.
    public static let userNotificationsFiltering = "com.apple.developer.usernotifications.filtering"
}

/// Whether this binary was built for a host such as LiveContainer/LCSign, where the guest app must
/// keep all persistent data in its own private sandbox and must never adopt an App Group supplied
/// by a later re-signing step.
public let rgIsSandboxOnlyBuild: Bool = {
    #if REZA_SANDBOX_ONLY
    return true
    #else
    return false
    #endif
}()

/// What the signature this process is *actually* running under grants, as opposed to what the build
/// declared.
///
/// This distinction is load-bearing for a re-signed build: the declared entitlements are replaced
/// wholesale by whatever the signing profile carries, and a free Apple ID carries close to nothing.
/// Several system frameworks respond to a missing entitlement by calling `abort()` rather than
/// returning an error — `-[INPreferences assertThisProcessHasSiriEntitlement]` and
/// `+[CKContainer defaultContainer]` both do, and both from inside a `dispatch_once`, where the
/// exception cannot be caught by anything. So the grant has to be checked before the call, not
/// recovered from after it.
///
/// Read out of the process's **own code signature**, not out of `embedded.mobileprovision`. The
/// profile is the wrong source twice over: an App Store build carries none at all (verified against
/// a decrypted store IPA — only `_CodeSignature` is present), and a re-signing tool is free to
/// install a profile that differs from what it actually signed with. The code signature is what the
/// kernel enforces, so it is the only answer that cannot disagree with reality.
private final class RGGrantedEntitlements {
    static let shared = RGGrantedEntitlements()

    private let lock = NSLock()
    private var didLoad = false
    private var values: [String: Any] = [:]

    /// Extracts the entitlements plist from the `LC_CODE_SIGNATURE` payload of this process's own
    /// executable. Memoised: it cannot change while the process runs.
    ///
    /// Walks Mach-O (thin or fat) headers to `LC_CODE_SIGNATURE` and reads the SuperBlob's
    /// `CSSLOT_ENTITLEMENTS` entry directly so launch only touches a few KB of the executable
    /// instead of faulting the entire binary into memory. Falls back to scanning only if the
    /// structured layout is unavailable.
    private func loadIfNeeded() {
        if self.didLoad {
            return
        }
        self.didLoad = true

        guard let url = Bundle.main.executableURL,
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            return
        }
        if let plist = Self.parseMachOEntitlements(in: data) {
            self.values = plist
            return
        }
        // CSMAGIC_EMBEDDED_ENTITLEMENTS, big-endian on disk (fallback).
        let magic = Data([0xfa, 0xde, 0x71, 0x71])
        var cursor = data.startIndex
        while let found = data.range(of: magic, in: cursor ..< data.endIndex) {
            cursor = found.upperBound
            if let plist = Self.parseEntitlementsBlob(in: data, at: found.lowerBound, limit: data.endIndex) {
                self.values = plist
                return
            }
        }
    }

    private static func readBE32(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24)
            | (UInt32(data[base + 1]) << 16)
            | (UInt32(data[base + 2]) << 8)
            | UInt32(data[base + 3])
    }

    private static func readBE64(_ data: Data, at offset: Int) -> UInt64? {
        guard let hi = readBE32(data, at: offset), let lo = readBE32(data, at: offset + 4) else { return nil }
        return (UInt64(hi) << 32) | UInt64(lo)
    }

    private static func readLE32(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private static func parseEntitlementsBlob(in data: Data, at start: Data.Index, limit: Data.Index) -> [String: Any]? {
        let offset = data.distance(from: data.startIndex, to: start)
        guard readBE32(data, at: offset) == 0xfade7171,
              let length = readBE32(data, at: offset + 4),
              length > 8, length < (1 << 20),
              let payloadStart = data.index(start, offsetBy: 8, limitedBy: limit),
              let blobEnd = data.index(start, offsetBy: Int(length), limitedBy: limit) else {
            return nil
        }
        let payload = data[payloadStart ..< blobEnd]
        guard let plist = (try? PropertyListSerialization.propertyList(from: payload, options: [], format: nil)) as? [String: Any],
              plist["application-identifier"] != nil else {
            return nil
        }
        return plist
    }

    private static func parseMachOEntitlements(in data: Data) -> [String: Any]? {
        guard let topMagic = readBE32(data, at: 0) else { return nil }
        var slices: [(offset: Int, size: Int)] = []
        if topMagic == 0xcafebabe { // FAT_MAGIC (32-bit)
            guard let count = readBE32(data, at: 4), count > 0, count <= 64 else { return nil }
            for i in 0 ..< Int(count) {
                let archOffset = 8 + i * 20
                guard let offset = readBE32(data, at: archOffset + 8),
                      let size = readBE32(data, at: archOffset + 12) else { continue }
                slices.append((Int(offset), Int(size)))
            }
        } else if topMagic == 0xcafebabf { // FAT_MAGIC_64
            guard let count = readBE32(data, at: 4), count > 0, count <= 64 else { return nil }
            for i in 0 ..< Int(count) {
                let archOffset = 8 + i * 32
                guard let offset = readBE64(data, at: archOffset + 8),
                      let size = readBE64(data, at: archOffset + 16),
                      offset <= UInt64(Int.max), size <= UInt64(Int.max) else { continue }
                slices.append((Int(offset), Int(size)))
            }
        } else {
            slices.append((0, data.count))
        }

        for slice in slices {
            let sliceEnd = slice.offset + slice.size
            guard slice.offset >= 0, slice.size >= 28, sliceEnd <= data.count,
                  let mhMagic = readLE32(data, at: slice.offset) else { continue }
            let headerSize: Int
            if mhMagic == 0xfeedfacf { // MH_MAGIC_64
                headerSize = 32
            } else if mhMagic == 0xfeedface { // MH_MAGIC
                headerSize = 28
            } else {
                continue
            }
            guard let ncmds = readLE32(data, at: slice.offset + 16), ncmds <= 4096 else { continue }
            var cmdOffset = slice.offset + headerSize
            for _ in 0 ..< Int(ncmds) {
                guard let cmd = readLE32(data, at: cmdOffset),
                      let cmdSize = readLE32(data, at: cmdOffset + 4),
                      cmdSize >= 8, cmdOffset + Int(cmdSize) <= sliceEnd else { break }
                if cmd == 0x1d && cmdSize >= 16 { // LC_CODE_SIGNATURE
                    guard let dataOff = readLE32(data, at: cmdOffset + 8),
                          let dataSize = readLE32(data, at: cmdOffset + 12) else { break }
                    let sigStart = slice.offset + Int(dataOff)
                    let sigEnd = sigStart + Int(dataSize)
                    guard sigStart >= slice.offset, sigEnd <= sliceEnd,
                          readBE32(data, at: sigStart) == 0xfade0cc0, // CSMAGIC_EMBEDDED_SIGNATURE
                          let blobCount = readBE32(data, at: sigStart + 8), blobCount <= 64 else { break }
                    let sigLimitIndex = data.index(data.startIndex, offsetBy: sigEnd)
                    for index in 0 ..< Int(blobCount) {
                        let entryOffset = sigStart + 12 + index * 8
                        guard let slotType = readBE32(data, at: entryOffset),
                              let relOffset = readBE32(data, at: entryOffset + 4) else { break }
                        if slotType == 5 { // CSSLOT_ENTITLEMENTS
                            let blobOffset = sigStart + Int(relOffset)
                            guard blobOffset >= sigStart, blobOffset < sigEnd else { continue }
                            let blobStartIndex = data.index(data.startIndex, offsetBy: blobOffset)
                            if let plist = parseEntitlementsBlob(in: data, at: blobStartIndex, limit: sigLimitIndex) {
                                return plist
                            }
                        }
                    }
                    break
                }
                cmdOffset += Int(cmdSize)
            }
        }
        return nil
    }

    func grants(_ key: String) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        return (self.values[key] as? Bool) == true
    }

    /// App Groups this process is actually entitled to, in the order the signature lists them.
    func appGroups() -> [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        return (self.values["com.apple.security.application-groups"] as? [String]) ?? []
    }

    func applicationIdentifier() -> String? {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        return self.values["application-identifier"] as? String
    }

    func keychainAccessGroups() -> [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.loadIfNeeded()
        return (self.values["keychain-access-groups"] as? [String]) ?? []
    }
}

/// Whether the signature this process is running under grants `entitlement`.
///
/// Gate any system call that aborts on a missing entitlement on this rather than on a build-time
/// flag: the build flag says what was *asked for*, which on a re-signed build is not what was got.
public func rgSignatureGrants(_ entitlement: String) -> Bool {
    return RGGrantedEntitlements.shared.grants(entitlement)
}

/// The App Group identifier derived from this build's bundle id.
///
/// Deriving it at runtime rather than baking in a constant is what makes the build re-signable: a
/// signing tool that renames the app to `<bundle id>.<team>` registers a matching
/// `group.<bundle id>.<team>`, and both sides line up without the binary being patched.
public func rgOwnAppGroupIdentifier() -> String {
    return "group.\(rgBaseBundleIdentifier())"
}

/// Candidate App Groups, in the order they are tried.
///
/// `group.<bundle id>` first: that is what a build signed by its own developer account gets, and a
/// signing tool that renames the app to `<bundle id>.<team>` registers a matching group, so both
/// sides line up with no patching.
///
/// Then the groups the signature actually grants. A re-signing tool cannot grant `group.<bundle id>`
/// — an App Group must be registered with Apple under the signing team — so it substitutes
/// identifiers from its own pre-registered pool and drops the one this build declared. Without this
/// step the app has no reachable shared container at all, and the extensions (notification service,
/// share sheet, widgets) are left unable to see the account: notification bodies stay as the
/// server's generic text and sharing cannot resolve a chat.
///
/// Sorted, so that the app and every extension independently arrive at the same choice. They each
/// read their own signature and get the same list, but not necessarily in the same order — ordering
/// by contents (say, "whichever already holds telegram-data") is what made them disagree before.
private func rgAppGroupCandidates() -> [String] {
    let own = rgOwnAppGroupIdentifier()
    let granted = RGGrantedEntitlements.shared.appGroups().filter { !$0.isEmpty }
    if granted.contains(own) {
        return [own]
    }
    return [own] + granted.sorted()
}

/// Caches only a *successful* resolution.
///
/// `containerURL(forSecurityApplicationGroupIdentifier:)` can return nil for a group this process is
/// entitled to when called very early in launch. Caching that first answer pinned the process to an
/// unreachable identifier for its lifetime, which surfaced as a launch-time "Error 2" on a build
/// that was otherwise fine — so a nil is never remembered.
private final class RGAppGroupResolution {
    static let shared = RGAppGroupResolution()

    private let lock = NSLock()
    private var resolved: (identifier: String, url: URL)?

    func resolve() -> (identifier: String, url: URL)? {
        // Compile-time policy, not a fallback: a sandbox-only binary must remain private even if a
        // host later re-signs it with one of the host's own App Group entitlements.
        guard !rgIsSandboxOnlyBuild else {
            return nil
        }

        self.lock.lock()
        if let resolved = self.resolved {
            self.lock.unlock()
            return resolved
        }
        self.lock.unlock()

        for candidate in rgAppGroupCandidates() {
            guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: candidate) else {
                continue
            }
            self.lock.lock()
            self.resolved = (candidate, url)
            self.lock.unlock()
            return (candidate, url)
        }
        return nil
    }
}

/// The App Group that was actually granted and resolved, or nil when this build intentionally uses
/// its private sandbox. Callers that configure optional sharing APIs should use this instead of
/// synthesizing `group.<bundle id>`.
public func rgResolvedAppGroupIdentifier() -> String? {
    return RGAppGroupResolution.shared.resolve()?.identifier
}

/// Pure decision helper for `rgOwnsDataContainerExclusively()`, exposed for offline tests.
public func rgIsExclusiveDataContainer(
    isSandboxOnly: Bool,
    bundleIdentifier: String?,
    resolvedAppGroup: String?,
    ownAppGroup: String
) -> Bool {
    if isSandboxOnly {
        return true
    }
    guard let bundleIdentifier, !bundleIdentifier.isEmpty,
          let resolvedAppGroup else {
        return false
    }
    return resolvedAppGroup == ownAppGroup
}

/// Whether this process exclusively owns its resolved data container (`group.<bundle id>` or the
/// private sandbox-only directory), rather than sharing an App Group borrowed from a third-party or
/// enterprise re-signing profile that co-resident apps may also store data in.
public func rgOwnsDataContainerExclusively() -> Bool {
    return rgIsExclusiveDataContainer(
        isSandboxOnly: rgIsSandboxOnlyBuild,
        bundleIdentifier: Bundle.main.bundleIdentifier,
        resolvedAppGroup: rgResolvedAppGroupIdentifier(),
        ownAppGroup: rgOwnAppGroupIdentifier()
    )
}

/// Pure decision helper for `rgOwnsKeychainExclusively()`, exposed for offline tests.
///
/// Keychain visibility is broader than the selected data container: iOS grants access to every
/// entry in `keychain-access-groups` (including `TEAMID.*` wildcards) and every entry in
/// `com.apple.security.application-groups`, and sandbox-only builds (such as LiveContainer /
/// LCSign) can share a host keychain.
public func rgIsExclusiveKeychain(
    isSandboxOnly: Bool,
    applicationIdentifier: String?,
    keychainAccessGroups: [String],
    appGroups: [String],
    ownAppGroup: String
) -> Bool {
    guard !isSandboxOnly,
          let appId = applicationIdentifier,
          !appId.isEmpty,
          !appId.contains("*") else {
        return false
    }
    let nonEmptyKeychainGroups = keychainAccessGroups.filter { !$0.isEmpty }
    if nonEmptyKeychainGroups.contains(where: { $0.contains("*") || $0 != appId }) {
        return false
    }
    let nonEmptyAppGroups = appGroups.filter { !$0.isEmpty }
    if nonEmptyAppGroups.contains(where: { $0 != ownAppGroup }) {
        return false
    }
    return true
}

/// Whether an unscoped Keychain delete can only affect this app's own items.
public func rgOwnsKeychainExclusively() -> Bool {
    guard rgOwnsDataContainerExclusively() else {
        return false
    }
    return rgIsExclusiveKeychain(
        isSandboxOnly: rgIsSandboxOnlyBuild,
        applicationIdentifier: RGGrantedEntitlements.shared.applicationIdentifier(),
        keychainAccessGroups: RGGrantedEntitlements.shared.keychainAccessGroups(),
        appGroups: RGGrantedEntitlements.shared.appGroups(),
        ownAppGroup: rgOwnAppGroupIdentifier()
    )
}

/// The App Group this process shares with the rest of the app.
///
/// Returns the identifier that actually **resolved**, not `group.<bundle id>`: it is also used as a
/// `UserDefaults` suite name, so returning an unreachable identifier would silently send every
/// shared setting to the process's own preferences instead of the container the extensions read.
public func rgAppGroupIdentifier() -> String {
    let result: String = rgResolvedAppGroupIdentifier() ?? rgOwnAppGroupIdentifier()

    #if DEBUG
    print("APP_GROUP_IDENTIFIER: \(result)")
    #endif

    return result
}

/// Defaults shared with extensions in a regular build, and ordinary app-sandbox defaults in the
/// LCSign sandbox-only variant.
public func rgSharedUserDefaults() -> UserDefaults? {
    if rgIsSandboxOnlyBuild {
        return .standard
    }
    return UserDefaults(suiteName: rgAppGroupIdentifier())
}

private func rgPrivateDataContainerURL() -> URL? {
    guard let applicationSupportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
        return nil
    }
    let result = applicationSupportURL.appendingPathComponent("Regram", isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        return result
    } catch {
        return nil
    }
}

/// Directory holding all of the app's data: the shared App Group container, so that the extensions
/// (notification service, share sheet, widgets) read and write the same database as the app.
///
/// In the explicit sandbox-only build variant this instead returns
/// `Library/Application Support/Regram` inside the main app sandbox. This is intentionally not an
/// automatic fallback: regular builds still fail when their shared container is unavailable, and
/// sandbox-only builds exclude extensions because an extension cannot enter the main app sandbox.
///
/// Records the outcome either way, see `rgRecordResolvedContainer`.
public func rgDataContainerURL() -> URL? {
    if rgIsSandboxOnlyBuild {
        guard let result = rgPrivateDataContainerURL() else {
            rgRecordResolvedContainer("unavailable:sandbox")
            return nil
        }
        rgRecordResolvedContainer("sandbox:\(result.path)")
        return result
    }

    guard let resolved = RGAppGroupResolution.shared.resolve() else {
        rgRecordResolvedContainer("unavailable:\(rgOwnAppGroupIdentifier())")
        return nil
    }
    rgRecordResolvedContainer("group:\(resolved.identifier)")
    return resolved.url
}

// MARK: Regram
/// Records which container the process ended up on, so the outcome can be read back off a device.
///
/// Written to `UserDefaults.standard` deliberately: that lands in the app's own
/// `Library/Preferences/<bundle id>.plist`, which is one of the few files a host can actually read
/// back over the device file service — the data directories Telegram creates carry a protection
/// class that makes them invisible to it. Without this, the fallback in `rgDataContainerURL()` hides
/// its own outcome: a build that quietly dropped to the private container looks identical to one
/// that got the App Group, except for symptoms (generic notification text) that have several other
/// possible causes.
private func rgRecordResolvedContainer(_ value: String) {
    let key = "rg_resolved_container"
    let defaults = UserDefaults.standard
    guard defaults.string(forKey: key) != value else {
        return
    }
    defaults.set(value, forKey: key)
}
