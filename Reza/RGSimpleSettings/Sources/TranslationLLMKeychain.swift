// MARK: Regram — credentials stay local and are excluded from settings backups.
import Foundation
import Security

private final class RGTranslationLLMKeychainCache {
    static let shared = RGTranslationLLMKeychainCache()
    private let lock = NSLock()
    private var cachedValue: String?

    func get(query: [String: Any]) -> String {
        self.lock.lock()
        if let cached = self.cachedValue {
            self.lock.unlock()
            return cached
        }
        self.lock.unlock()
        var readQuery = query
        readQuery[kSecReturnData as String] = true
        readQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(readQuery as CFDictionary, &result)
        let value: String
        if status == errSecSuccess, let data = result as? Data {
            value = String(data: data, encoding: .utf8) ?? ""
        } else {
            value = ""
        }
        if status == errSecSuccess || status == errSecItemNotFound {
            self.lock.lock()
            if self.cachedValue == nil {
                self.cachedValue = value
            }
            self.lock.unlock()
        }
        return value
    }

    func set(_ value: String) {
        self.lock.lock()
        self.cachedValue = value
        self.lock.unlock()
    }
}

public extension RGSimpleSettings {
    var translationLLMAPIKey: String {
        return RGTranslationLLMKeychainCache.shared.get(query: Self.translationLLMKeychainQuery)
    }

    @discardableResult
    func setTranslationLLMAPIKey(_ value: String) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = Self.translationLLMKeychainQuery
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            let ok = status == errSecSuccess || status == errSecItemNotFound
            if ok { RGTranslationLLMKeychainCache.shared.set("") }
            return ok
        }
        let update: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(update, uniquingKeysWith: { _, new in new }) as CFDictionary, nil)
        }
        let ok = status == errSecSuccess
        if ok { RGTranslationLLMKeychainCache.shared.set(value) }
        return ok
    }

    private static var translationLLMKeychainQuery: [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Regram") + ".translation.llm",
            kSecAttrAccount as String: "api-key",
            kSecAttrSynchronizable as String: false
        ]
    }
}
