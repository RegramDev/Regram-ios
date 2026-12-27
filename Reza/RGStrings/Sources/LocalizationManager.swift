import Foundation

import RGLogging
import AppBundle


public let RGFallbackLocale = "en"

public class RGLocalizationManager {
    
    public static let shared = RGLocalizationManager()
    
    private let appBundle: Bundle
    // MARK: Regram — lazy-load bundled locale dictionaries on demand instead of parsing all .lproj files at launch.
    private let localizationsLock = NSLock()
    private let bundleLocalizations: [String: String]
    private var localizations: [String: [String: String]] = [:]
    private let fallbackMappings: [String: String] = [
        // "from": "to"
        "zh-hant": "zh-hans",
        "be": "ru",
        "nb": "no",
        "ckb": "ku",
        "sdh": "ku"
    ]
    
    private init() {
        self.appBundle = getAppBundle()
        var available: [String: String] = [:]
        for locale in self.appBundle.localizations where locale != "Base" {
            let normalized = locale.lowercased().replacingOccurrences(of: "_", with: "-")
            if available[normalized] == nil {
                available[normalized] = locale
            }
        }
        self.bundleLocalizations = available
    }
    
    public func localizedString(_ key: String, _ locale: String = RGFallbackLocale, args: CVarArg...) -> String {
        return self.localizedString(key, locale, arguments: args)
    }

    public func localizedString(_ key: String, _ locale: String, arguments: [CVarArg]) -> String {
        let sanitizedLocale = self.sanitizeLocale(locale)
        if let localizedString = findLocalizedString(forKey: key, inLocale: sanitizedLocale) {
            if arguments.isEmpty {
                return localizedString.replacingOccurrences(of: "%%", with: "%")
            } else {
                return String(format: localizedString, locale: Locale(identifier: sanitizedLocale), arguments: arguments)
            }
        }
        
        RGLogger.shared.log("Strings", "Missing string for key: \(key) in locale: \(locale)")
        return key
    }
    
    private func dictionary(for locale: String) -> [String: String] {
        self.localizationsLock.lock()
        if let cached = self.localizations[locale] {
            self.localizationsLock.unlock()
            return cached
        }
        let loaded: [String: String]
        if let bundleLocale = self.bundleLocalizations[locale] {
            loaded = self.loadLocalDictionary(for: bundleLocale)
        } else {
            loaded = [:]
        }
        self.localizations[locale] = loaded
        self.localizationsLock.unlock()
        return loaded
    }

    private func loadLocalDictionary(for locale: String) -> [String: String] {
        guard let path = self.appBundle.path(forResource: "RGLocalizable", ofType: "strings", inDirectory: nil, forLocalization: locale) else {
            return [:]
        }

        guard let dictionary = NSDictionary(contentsOf: URL(fileURLWithPath: path)) as? [String: String] else {
            return [:]
        }

        return dictionary
    }
    
    public func downloadLocale(_ locale: String) {
        // MARK: Regram — bundled RGLocalizable.strings are authoritative; avoid unproxied background downloads.
        let _ = locale
    }
    
    public func localizedStringIfPresent(_ key: String, _ locale: String) -> String? {
        let sanitizedLocale = self.sanitizeLocale(locale)
        return self.findLocalizedString(forKey: key, inLocale: sanitizedLocale, fallbackToDefault: sanitizedLocale == RGFallbackLocale)
    }

    public func canonicalLocale(_ locale: String) -> String {
        return self.sanitizeLocale(locale)
    }

    public func preferredLocale(primary: String, secondary: String?) -> String {
        let normalized = sanitizeLocale(primary)
        if self.bundleLocalizations[normalized] != nil { return normalized }
        return secondary.map(sanitizeLocale) ?? RGFallbackLocale
    }

    private func sanitizeLocale(_ locale: String) -> String {
        var value = locale.lowercased().replacingOccurrences(of: "_", with: "-")
        if value.hasSuffix("-raw") { value = String(value.dropLast(4)) }
        if value == "zh" || value == "zhcn" || value == "zhcncc" || value == "zhhans" || value == "classic-zh-cn" || value.hasPrefix("zh-cn") || value.hasPrefix("zh-sg") || value.hasPrefix("zh-hans") { return "zh-hans" }
        if value == "zhtw" || value == "zhhk" || value == "zhhant" || value == "taiwan" || value == "hongkong" || value == "cantonese" || value.hasPrefix("zh-tw") || value.hasPrefix("zh-hk") || value.hasPrefix("zh-mo") || value.hasPrefix("zh-hant") { return "zh-hant" }
        if value == "nb" { return "no" }
        if value.hasPrefix("pt-") { return "pt" }
        if self.bundleLocalizations[value] != nil { return value }
        return value.split(separator: "-").first.map(String.init) ?? RGFallbackLocale
    }

    private func findLocalizedString(forKey key: String, inLocale locale: String, fallbackToDefault: Bool = true) -> String? {
        if let string = self.dictionary(for: locale)[key], !string.isEmpty {
            return string
        }
        if let fallbackLocale = self.fallbackMappings[locale] {
            return self.findLocalizedString(forKey: key, inLocale: fallbackLocale, fallbackToDefault: fallbackToDefault)
        }
        if fallbackToDefault && locale != RGFallbackLocale {
            return self.dictionary(for: RGFallbackLocale)[key]
        }
        return nil
    }

}

public func i18n(_ key: String, _ locale: String = RGFallbackLocale, _ args: CVarArg...) -> String {
    RGLocalizationManager.shared.localizedString(key, locale, arguments: args)
}


public extension String {
    func i18n(_ locale: String = RGFallbackLocale, args: CVarArg...) -> String {
        return RGLocalizationManager.shared.localizedString(self, locale, arguments: args)
    }
}
