import RGAppGroupIdentifier
import RGSimpleSettings
import RGStrings
import RGLogging
import UIKit
import Foundation
import Security

private let dbResetKey = "rg_db_reset"
private let dbHardResetKey = "rg_db_hard_reset"
// MARK: Regram — full wipe, see rgFullWipeIfNeeded.
private let fullWipeKey = "rg_full_wipe"

private func rgDefaultDataPath() -> String? {
    guard let containerUrl = rgDataContainerURL() else {
        return nil
    }
    return (containerUrl.path as NSString).appendingPathComponent("telegram-data")
}

private func rgDismissAlertIfPresented(_ alert: UIAlertController, completion: @escaping () -> Void) {
    if alert.presentingViewController != nil && !alert.isBeingDismissed {
        alert.dismiss(animated: false, completion: completion)
    } else {
        DispatchQueue.main.async(execute: completion)
    }
}

public func rgDBResetIfNeeded(databasePath: String, present: ((UIViewController) -> ())?) {
    guard UserDefaults.standard.bool(forKey: dbResetKey) else {
        return
    }
    UserDefaults.standard.set(false, forKey: dbResetKey)
    NSLog("[RG.DBReset] Resetting DB with system settings")
    let alert = UIAlertController(
        title: "Metadata Reset.\nDO NOT CLOSE THE APP\nPlease wait...",
        message: nil,
        preferredStyle: .alert
    )
    present?(alert)
    DispatchQueue.global(qos: .userInitiated).async {
        let resultError: Error?
        do {
            try FileManager.default.removeItem(atPath: databasePath)
            NSLog("[RG.DBReset] Done. Reset completed")
            resultError = nil
        } catch {
            NSLog("[RG.DBReset] ERROR. Failed to reset database: \(error)")
            resultError = error
        }
        DispatchQueue.main.async {
            let resultAlert: UIAlertController
            if let resultError {
                resultAlert = UIAlertController(
                    title: "ERROR. Failed to Reset database",
                    message: "\(resultError)",
                    preferredStyle: .alert
                )
                resultAlert.addAction(UIAlertAction(title: "OK", style: .default))
            } else {
                resultAlert = UIAlertController(
                    title: "Metadata Reset completed",
                    message: nil,
                    preferredStyle: .alert
                )
                resultAlert.addAction(UIAlertAction(title: "Restart App", style: .cancel) { _ in
                    exit(0)
                })
                resultAlert.addAction(UIAlertAction(title: "OK", style: .default))
            }
            rgDismissAlertIfPresented(alert) {
                present?(resultAlert)
            }
        }
    }
}

// MARK: Regram
/// Deletes everything this build persists, and returns the names it could not remove.
public func rgEraseAllLocalData() -> [String] {
    var failures: [String] = []
    let fileManager = FileManager.default
    let ownsContainerExclusively = rgOwnsDataContainerExclusively()

    // 1. The data container's contents.
    //    When sharing a borrowed App Group container with other apps signed under the same
    //    enterprise / re-signing profile, only remove Telegram's own `telegram-data` directory so
    //    co-resident apps' files and shared Library state (including shared Library/Sounds and
    //    Library/Preferences) remain intact.
    if let containerPath = rgDataContainerURL()?.path {
        if ownsContainerExclusively {
            if let items = try? fileManager.contentsOfDirectory(atPath: containerPath) {
                for item in items {
                    let path = (containerPath as NSString).appendingPathComponent(item)
                    do {
                        try fileManager.removeItem(atPath: path)
                        NSLog("[RG.FullWipe] removed %@", item)
                    } catch {
                        NSLog("[RG.FullWipe] failed to remove %@: %@", item, "\(error)")
                        failures.append(item)
                    }
                }
            }
        } else {
            let telegramDataPath = (containerPath as NSString).appendingPathComponent("telegram-data")
            if fileManager.fileExists(atPath: telegramDataPath) {
                do {
                    try fileManager.removeItem(atPath: telegramDataPath)
                    NSLog("[RG.FullWipe] removed telegram-data (shared container)")
                } catch {
                    NSLog("[RG.FullWipe] failed to remove telegram-data: %@", "\(error)")
                    failures.append("telegram-data")
                }
            }
        }
    }

    // 2. The app's own sandbox: Documents, Library, tmp (anything not in the group container).
    for directory in [FileManager.SearchPathDirectory.documentDirectory, .libraryDirectory, .cachesDirectory] {
        guard let url = fileManager.urls(for: directory, in: .userDomainMask).first else {
            continue
        }
        if let items = try? fileManager.contentsOfDirectory(atPath: url.path) {
            for item in items {
                let _ = try? fileManager.removeItem(atPath: (url.path as NSString).appendingPathComponent(item))
            }
        }
    }
    let tempPath = NSTemporaryDirectory()
    if let tempItems = try? fileManager.contentsOfDirectory(atPath: tempPath) {
        for item in tempItems {
            let _ = try? fileManager.removeItem(atPath: (tempPath as NSString).appendingPathComponent(item))
        }
    }

    // 3. Standard and group defaults — the group suite is gone with its directory when exclusive.
    //    Never drop the entire shared App Group persistent domain when sharing the group with
    //    other apps signed by the same certificate.
    if let bundleId = Bundle.main.bundleIdentifier {
        UserDefaults.standard.removePersistentDomain(forName: bundleId)
    }
    if !rgIsSandboxOnlyBuild, let appGroupIdentifier = rgResolvedAppGroupIdentifier() {
        if ownsContainerExclusively {
            UserDefaults(suiteName: appGroupIdentifier)?.removePersistentDomain(forName: appGroupIdentifier)
        } else if let sharedDefaults = UserDefaults(suiteName: appGroupIdentifier) {
            for key in RGSimpleSettings.sharedUserDefaultsKeys {
                sharedDefaults.removeObject(forKey: key)
            }
            sharedDefaults.synchronize()
        }
    }
    UserDefaults.standard.synchronize()

    // 4. Keychain items (passcode, TON wallet vault/journals, Mini App secure storage, hardware
    //    keys, and Reza API/update credentials) live outside the container. Only wipe unscoped
    //    keychain classes when this build's entitlements prove exclusive keychain ownership; in
    //    shared, wildcard-keychain, multi-App-Group, or sandbox-only host builds, delete only
    //    Telegram/Reza's known items so co-resident apps keep their keychain items.
    if rgOwnsKeychainExclusively() {
        for secClass in [kSecClassGenericPassword, kSecClassInternetPassword, kSecClassCertificate, kSecClassKey, kSecClassIdentity] {
            let query: [CFString: Any] = [kSecClass: secClass]
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound {
                NSLog("[RG.FullWipe] keychain class %@ delete status %d", "\(secClass)", status)
            }
        }
    } else {
        let bundlePrefix = Bundle.main.bundleIdentifier ?? "Regram"
        let knownServices: [String] = [
            "org.telegram.passcode.v1",
            "org.telegram.ton-wallet.vault.v1.biometric",
            "TMASecureStorage",
            "\(bundlePrefix).app-update",
            "\(bundlePrefix).summary.llm",
            "\(bundlePrefix).transcription.stt",
            "\(bundlePrefix).translation.llm"
        ]
        for service in knownServices {
            let query: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service
            ]
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound {
                NSLog("[RG.FullWipe] keychain service %@ delete status %d", service, status)
            }
        }

        // Dynamic TON Wallet v2 services use per-namespace suffixes ("org.telegram.ton-wallet.*").
        // Skip generic Apple boilerplate ("bundleSeedID") and unused third-party RSA tags.
        let walletServicePrefix = "org.telegram.ton-wallet."
        let walletSearchQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitAll
        ]
        var walletResult: CFTypeRef?
        let walletListStatus = SecItemCopyMatching(walletSearchQuery as CFDictionary, &walletResult)
        if walletListStatus == errSecSuccess, let items = walletResult as? [[String: Any]] {
            for item in items {
                guard let service = item[kSecAttrService as String] as? String,
                      service.hasPrefix(walletServicePrefix),
                      let account = item[kSecAttrAccount as String] as? String else {
                    continue
                }
                var deleteQuery: [CFString: Any] = [
                    kSecClass: kSecClassGenericPassword,
                    kSecAttrService: service,
                    kSecAttrAccount: account
                ]
                if let accessGroup = item[kSecAttrAccessGroup as String] as? String {
                    deleteQuery[kSecAttrAccessGroup] = accessGroup
                }
                let status = SecItemDelete(deleteQuery as CFDictionary)
                if status != errSecSuccess && status != errSecItemNotFound {
                    NSLog("[RG.FullWipe] keychain wallet service %@ delete status %d", service, status)
                }
            }
        } else if walletListStatus != errSecSuccess && walletListStatus != errSecItemNotFound {
            NSLog("[RG.FullWipe] keychain wallet enumeration status %d", walletListStatus)
        }

        // Hardware / Secure Enclave EC keys created by BuildConfig and LocalAuth (WebApp biometrics).
        let exactKeyTags: Set<Data> = [
            Data("telegramApplicationSecretKey_v3".utf8),
            Data("telegramApplicationSecretKey_v3_check".utf8)
        ]
        let localAuthKeyTagPrefix = Data("$#_".utf8)
        let ownAccessGroupSuffix = ".\(rgBaseBundleIdentifier())"
        let keySearchQuery: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitAll
        ]
        var keyResult: CFTypeRef?
        let keyListStatus = SecItemCopyMatching(keySearchQuery as CFDictionary, &keyResult)
        if keyListStatus == errSecSuccess, let items = keyResult as? [[String: Any]] {
            for item in items {
                guard let tag = item[kSecAttrApplicationTag as String] as? Data else {
                    continue
                }
                let accessGroup = item[kSecAttrAccessGroup as String] as? String
                let belongsToOwnBundle = (accessGroup == nil) || (accessGroup?.hasSuffix(ownAccessGroupSuffix) == true)
                let isOwnTelegramKey = belongsToOwnBundle && (exactKeyTags.contains(tag) || tag.starts(with: localAuthKeyTagPrefix))
                guard isOwnTelegramKey else {
                    continue
                }
                var deleteQuery: [CFString: Any] = [
                    kSecClass: kSecClassKey,
                    kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                    kSecAttrApplicationTag: tag
                ]
                if let accessGroup {
                    deleteQuery[kSecAttrAccessGroup] = accessGroup
                }
                let status = SecItemDelete(deleteQuery as CFDictionary)
                if status != errSecSuccess && status != errSecItemNotFound {
                    NSLog("[RG.FullWipe] keychain ec key delete status %d", status)
                }
            }
        } else if keyListStatus != errSecSuccess && keyListStatus != errSecItemNotFound {
            NSLog("[RG.FullWipe] keychain ec key enumeration status %d", keyListStatus)
        }
    }

    NSLog("[RG.FullWipe] Done. failures=%@", "\(failures)")
    return failures
}

// MARK: Regram
/// A genuine factory reset, unlike `rgHardReset` which deliberately keeps accounts logged in.
///
/// Deleting the app is normally enough to start over, since `rgDataContainerURL()` keeps the data in
/// a container iOS removes with the app. This exists for the cases that does not cover: wiping
/// without uninstalling, and clearing a shared App Group container that a re-signing tool keeps
/// alive by handing the same group to everything it signs.
///
/// Wipes the container (`telegram-data`, shared defaults, caches), the app's own sandbox and the
/// keychain, so the next launch is the same as a first install. Triggered from the iOS Settings
/// toggle `rg_full_wipe`, which lives in `UserDefaults.standard` — not in the container being
/// deleted — so the flag itself survives long enough to be read and cleared.
@discardableResult
public func rgFullWipeIfNeeded(present: @escaping (UIViewController, @escaping () -> Void) -> Void) -> Bool {
    guard UserDefaults.standard.bool(forKey: fullWipeKey) else { return false }
    let lang = RGLocalizationManager.shared.preferredLocale(primary: UserDefaults.standard.string(forKey: "Regram.Reset.Language") ?? Locale.preferredLanguages.first ?? "en", secondary: nil)
    guard rgDataContainerURL() != nil else {
        let alert = UIAlertController(title: "EraseData.Title".i18n(lang), message: "EraseData.ContainerUnavailable".i18n(lang), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "EraseData.Close".i18n(lang), style: .cancel) { _ in exit(0) })
        present(alert, {})
        return true
    }
    let confirm = UIAlertController(title: "EraseData.Title".i18n(lang), message: "EraseData.Confirm".i18n(lang), preferredStyle: .alert)
    confirm.addAction(UIAlertAction(title: "Common.Cancel".i18n(lang), style: .cancel) { _ in
        RGLaunchResetCoordinator.resolve(.fullWipe)
        exit(0)
    })
    confirm.addAction(UIAlertAction(title: "EraseData.Action".i18n(lang), style: .destructive) { _ in
        RGLaunchResetCoordinator.resolve(.fullWipe)
        // UIKit has already dismissed `confirm` before invoking this action handler; present on next tick.
        DispatchQueue.main.async {
            let progress = UIAlertController(title: "EraseData.Progress".i18n(lang), message: nil, preferredStyle: .alert)
            present(progress) {
                DispatchQueue.global(qos: .userInitiated).async {
                    let failures = rgEraseAllLocalData()
                    DispatchQueue.main.async {
                        let done = UIAlertController(title: (failures.isEmpty ? "EraseData.Done" : "EraseData.Errors").i18n(lang), message: failures.isEmpty ? "EraseData.DoneNotice".i18n(lang) : "EraseData.ErrorsNotice".i18n(lang, args: failures.joined(separator: ", ")), preferredStyle: .alert)
                        done.addAction(UIAlertAction(title: "EraseData.Close".i18n(lang), style: .cancel) { _ in exit(0) })
                        rgDismissAlertIfPresented(progress) { present(done, {}) }
                    }
                }
            }
        }
    })
    present(confirm, {})
    return true
}

@discardableResult
public func rgHardReset(dataPath: String? = nil, present: ((UIViewController) -> ())?, beforePresent: (() -> ())? = nil) -> Bool {
    guard UserDefaults.standard.bool(forKey: dbHardResetKey) else {
        return false
    }
    beforePresent?()
    guard let dataPath = dataPath ?? rgDefaultDataPath() else {
        NSLog("[RG.DBReset] ERROR. Reset All failed: Error 2")
        let failAlert = UIAlertController(
            title: "ERROR. Reset All failed",
            message: "Error 2",
            preferredStyle: .alert
        )
        present?(failAlert)
        return true
    }
    let startAlert = UIAlertController(
        title: "ATTENTION",
        message: "Confirm RESET ALL?",
        preferredStyle: .alert
    )
    
    startAlert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
        RGLaunchResetCoordinator.resolve(.database)
        exit(0)
    })
    startAlert.addAction(UIAlertAction(title: "RESET", style: .destructive) { _ in
        let ensureAlert = UIAlertController(
            title: "⚠️ ATTENTION ⚠️",
            message: "ARE YOU SURE you want to make a RESET ALL?",
            preferredStyle: .alert
        )
        
        ensureAlert.addAction(UIAlertAction(title: "RESET NOW", style: .destructive) { _ in
            RGLaunchResetCoordinator.resolve(.database)
            NSLog("[RG.DBReset] Reset All with system settings")
            DispatchQueue.main.async {
                let alert = UIAlertController(
                    title: "Reset All.\nDO NOT CLOSE THE APP\nPlease wait...",
                    message: nil,
                    preferredStyle: .alert
                )
                present?(alert)
                DispatchQueue.global(qos: .userInitiated).async {
                    let resultError: Error?
                    do {
                        let fileManager = FileManager.default
                        for metadataItem in ["db", "guard_db", "media", "spotlight"] {
                            let metadataItemPath = (dataPath as NSString).appendingPathComponent("accounts-metadata/\(metadataItem)")
                            if fileManager.fileExists(atPath: metadataItemPath) {
                                NSLog("[RG.DBReset] Trying to delete accounts-metadata/\(metadataItem)")
                                try fileManager.removeItem(atPath: metadataItemPath)
                                NSLog("[RG.DBReset] OK. Deleted accounts-metadata/\(metadataItem)")
                            }
                        }
                        let contents = try fileManager.contentsOfDirectory(atPath: dataPath)

                        // Filter directories that match our criteria
                        let accountDirectories = contents.compactMap { filename in
                            let fullPath = (dataPath as NSString).appendingPathComponent(filename)

                            var isDirectory: ObjCBool = false
                            if fileManager.fileExists(atPath: fullPath, isDirectory: &isDirectory), isDirectory.boolValue {
                                if filename.hasPrefix("account-") {
                                    return fullPath
                                }
                            }
                            return nil
                        }

                        NSLog("[RG.DBReset] Found \(accountDirectories.count) account dirs...")
                        var deletedPostboxCount = 0
                        for accountDir in accountDirectories {
                            let accountName = (accountDir as NSString).lastPathComponent
                            let postboxPath = (accountDir as NSString).appendingPathComponent("postbox")

                            var isPostboxDir: ObjCBool = false
                            if fileManager.fileExists(atPath: postboxPath, isDirectory: &isPostboxDir), isPostboxDir.boolValue {
                                // Delete postbox/db
                                let dbPath = (postboxPath as NSString).appendingPathComponent("db")
                                var isDbDir: ObjCBool = false
                                if fileManager.fileExists(atPath: dbPath, isDirectory: &isDbDir), isDbDir.boolValue {
                                    NSLog("[RG.DBReset] Trying to delete postbox/db in: \(accountName)")
                                    try fileManager.removeItem(atPath: dbPath)
                                    NSLog("[RG.DBReset] OK. Deleted postbox/db directory in: \(accountName)")
                                }

                                // Delete postbox/media
                                let mediaPath = (postboxPath as NSString).appendingPathComponent("media")
                                var isMediaDir: ObjCBool = false
                                if fileManager.fileExists(atPath: mediaPath, isDirectory: &isMediaDir), isMediaDir.boolValue {
                                    NSLog("[RG.DBReset] Trying to delete postbox/media in: \(accountName)")
                                    try fileManager.removeItem(atPath: mediaPath)
                                    NSLog("[RG.DBReset] OK. Deleted postbox/media directory in: \(accountName)")
                                }

                                deletedPostboxCount += 1
                            }
                        }

                        NSLog("[RG.DBReset] Done. Reset All completed")
                        resultError = nil
                    } catch {
                        NSLog("[RG.DBReset] ERROR. Reset All failed: \(error)")
                        resultError = error
                    }
                    DispatchQueue.main.async {
                        let resultAlert: UIAlertController
                        if let resultError {
                            resultAlert = UIAlertController(
                                title: "ERROR. Reset All failed",
                                message: "\(resultError)",
                                preferredStyle: .alert
                            )
                            resultAlert.addAction(UIAlertAction(title: "Close", style: .cancel) { _ in
                                exit(0)
                            })
                        } else {
                            resultAlert = UIAlertController(
                                title: "Reset All completed",
                                message: nil,
                                preferredStyle: .alert
                            )
                            resultAlert.addAction(UIAlertAction(title: "Restart App", style: .cancel) { _ in
                                exit(0)
                            })
                        }
                        rgDismissAlertIfPresented(alert) {
                            present?(resultAlert)
                        }
                    }
                }
            }
        })
        ensureAlert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            RGLaunchResetCoordinator.resolve(.database)
            exit(0)
        })
        
        present?(ensureAlert)
    })
             
    present?(startAlert)
    return true
}
