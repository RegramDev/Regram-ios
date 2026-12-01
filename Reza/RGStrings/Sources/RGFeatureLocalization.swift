// MARK: Regram — share the existing localization and formatting behavior with feature components.
import Foundation
public func rgFeatureI18n(_ key: String, _ language: String = "en", args: String...) -> String {
    return RGLocalizationManager.shared.localizedString(key, language, arguments: args)
}
public final class RGFeatureLocalization {
    public static let shared = RGFeatureLocalization()
    public func localizedString(_ key: String, _ language: String = "en", args: String...) -> String {
        return RGLocalizationManager.shared.localizedString(key, language, arguments: args)
    }
}
