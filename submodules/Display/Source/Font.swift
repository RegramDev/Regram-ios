import Foundation
import UIKit
// MARK: Regram — scoped, cached typography; semantic monospace and icon fonts stay independent.
import RGSimpleSettings
import RGTypography

public struct Font {
    // MARK: Regram — font roles are explicit across message renderers.
    public typealias Area = RGFontArea
    public enum Design {
        case regular
        case serif
        case monospace
        case round
        case camera
        
        var key: String {
            switch self {
            case .regular:
                return "regular"
            case .serif:
                return "serif"
            case .monospace:
                return "monospace"
            case .round:
                return "round"
            case .camera:
                return "camera"
            }
        }
    }
    
    public struct Traits: OptionSet {
        public var rawValue: Int32
        
        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }
        
        public init() {
            self.rawValue = 0
        }
        
        public static let italic = Traits(rawValue: 1 << 0)
        public static let monospacedNumbers = Traits(rawValue: 1 << 1)
        public static let alternateDollarSign = Traits(rawValue: 1 << 2)
    }
    
    public enum Width {
        case standard
        case condensed
        case compressed
        case expanded
        
        @available(iOS 16.0, *)
        var width: UIFont.Width {
            switch self {
            case .standard:
                return .standard
            case .condensed:
                return .condensed
            case .compressed:
                return .compressed
            case .expanded:
                return .expanded
            }
        }
        
        var key: String {
            switch self {
            case .standard:
                return "standard"
            case .condensed:
                return "condensed"
            case .compressed:
                return "compressed"
            case .expanded:
                return "expanded"
            }
        }
    }
    
    public enum Weight {
        case regular
        case thin
        case light
        case medium
        case semibold
        case bold
        case heavy
        
        var isBold: Bool {
            switch self {
                case .medium, .semibold, .bold, .heavy:
                    return true
                default:
                    return false
            }
        }
        
        var weight: UIFont.Weight {
            switch self {
                case .thin:
                    return .thin
                case .light:
                    return .light
                case .medium:
                    return .medium
                case .semibold:
                    return .semibold
                case .bold:
                    return .bold
                case .heavy:
                    return .heavy
                default:
                    return .regular
            }
        }
        
        var key: String {
            switch self {
            case .regular:
                return "regular"
            case .thin:
                return "thin"
            case .light:
                return "light"
            case .medium:
                return "medium"
            case .semibold:
                return "semibold"
            case .bold:
                return "bold"
            case .heavy:
                return "heavy"
            }
        }
    }
    
    // MARK: Regram — value-typed cache key keyed by snapshot revision to eliminate per-call string allocations.
    private struct FontCacheKey: Hashable {
        let sizeBits: UInt64
        let design: Design
        let weight: Weight
        let width: Width
        let traits: Int32
        let area: RGFontArea
    }

    private final class Cache {
        private var lock: pthread_rwlock_t
        private var revision: UInt64 = 0
        private var fonts: [FontCacheKey: UIFont] = [:]
        
        init() {
            self.lock = pthread_rwlock_t()
            let status = pthread_rwlock_init(&self.lock, nil)
            assert(status == 0)
        }
        
        func get(_ key: FontCacheKey, revision: UInt64) -> UIFont? {
            let font: UIFont?
            pthread_rwlock_rdlock(&self.lock)
            font = self.revision == revision ? self.fonts[key] : nil
            pthread_rwlock_unlock(&self.lock)
            return font
        }
        
        func set(_ font: UIFont, key: FontCacheKey, revision: UInt64) {
            pthread_rwlock_wrlock(&self.lock)
            if self.revision != revision {
                self.fonts.removeAll(keepingCapacity: true)
                self.revision = revision
            }
            self.fonts[key] = font
            pthread_rwlock_unlock(&self.lock)
        }
    }

    private static let cache = Cache()
    
    public static func with(size: CGFloat, design: Design = .regular, weight: Weight = .regular, width: Width = .standard, traits: Traits = [], area: RGFontArea = .interface) -> UIFont {
        let snapshot = RGSimpleSettings.shared.fontConfigurationSnapshot
        return self.with(size: size, design: design, weight: weight, width: width, traits: traits, area: area, snapshot: snapshot)
    }

    private static func with(size: CGFloat, design: Design = .regular, weight: Weight = .regular, width: Width = .standard, traits: Traits = [], area: RGFontArea = .interface, snapshot: RGFontConfigurationSnapshot) -> UIFont {
        // MARK: Regram — both script choices participate in the font cache and scope selection.
        let fontArea: RGFontArea = design == .regular && width == .standard ? area : .system
        let key = FontCacheKey(sizeBits: Double(size).bitPattern, design: design, weight: weight, width: width, traits: traits.rawValue, area: fontArea)
        
        if let cachedFont = self.cache.get(key, revision: snapshot.revision) {
            return cachedFont
        }
        let usesCustom: Bool
        switch fontArea {
        case .interface: usesCustom = snapshot.usesInterface
        case .messages: usesCustom = snapshot.usesMessages
        case .system: usesCustom = false
        }
        if usesCustom, let custom = RGTypography.font(configuration: snapshot.configuration, area: fontArea, size: size, weight: weight.weight, italic: traits.contains(.italic)) {
            var font = custom
            if traits.contains(.monospacedNumbers) {
                font = UIFont(descriptor: custom.fontDescriptor.addingAttributes([.featureSettings: [
                    [UIFontDescriptor.FeatureKey.featureIdentifier.rawValue: kNumberSpacingType, UIFontDescriptor.FeatureKey.typeIdentifier.rawValue: kMonospacedNumbersSelector]
                ]]), size: size)
            }
            self.cache.set(font, key: key, revision: snapshot.revision)
            return font
        }
        if #available(iOS 13.0, *), design != .camera {
            let descriptor: UIFontDescriptor
            if #available(iOS 14.0, *) {
                descriptor = UIFont.systemFont(ofSize: size).fontDescriptor
            } else {
                descriptor = UIFont.systemFont(ofSize: size, weight: weight.weight).fontDescriptor
            }

            var symbolicTraits = descriptor.symbolicTraits
            if traits.contains(.italic) {
                symbolicTraits.insert(.traitItalic)
            }
            var updatedDescriptor: UIFontDescriptor? = descriptor.withSymbolicTraits(symbolicTraits)
            var featureSettings: [[String: Any]] = []
            if traits.contains(.monospacedNumbers) {
                featureSettings.append([
                    UIFontDescriptor.FeatureKey.featureIdentifier.rawValue: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.typeIdentifier.rawValue: kMonospacedNumbersSelector
                ])
            }
            if traits.contains(.alternateDollarSign) {
                featureSettings.append([
                    kCTFontOpenTypeFeatureTag as String: "cv09",
                    kCTFontOpenTypeFeatureValue as String: 1
                ])
            }
            if !featureSettings.isEmpty {
                updatedDescriptor = updatedDescriptor?.addingAttributes([
                    UIFontDescriptor.AttributeName.featureSettings: featureSettings
                ])
            }
            switch design {
                case .serif:
                    updatedDescriptor = updatedDescriptor?.withDesign(.serif)
                case .monospace:
                    updatedDescriptor = updatedDescriptor?.withDesign(.monospaced)
                case .round:
                    updatedDescriptor = updatedDescriptor?.withDesign(.rounded)
                default:
                    updatedDescriptor = updatedDescriptor?.withDesign(.default)
            }
            if #available(iOS 14.0, *) {
                if weight != .regular {
                    updatedDescriptor = updatedDescriptor?.addingAttributes([
                        UIFontDescriptor.AttributeName.traits: [UIFontDescriptor.TraitKey.weight: weight.weight]
                    ])
                }
            }
            if #available(iOS 16.0, *) {
                if width != .standard {
                    updatedDescriptor = updatedDescriptor?.addingAttributes([
                        UIFontDescriptor.AttributeName.traits: [UIFontDescriptor.TraitKey.width: width.width]
                    ])
                }
            }
            
            let font: UIFont
            if let updatedDescriptor = updatedDescriptor {
                font = UIFont(descriptor: updatedDescriptor, size: size)
            } else {
                font = UIFont(descriptor: descriptor, size: size)
            }
            
            self.cache.set(font, key: key, revision: snapshot.revision)
            
            return font
        } else {
            let font: UIFont
            switch design {
                case .regular, .round:
                    if traits.contains(.italic) {
                        if let descriptor = UIFont.systemFont(ofSize: size, weight: weight.weight).fontDescriptor.withSymbolicTraits([.traitItalic]) {
                            font = UIFont(descriptor: descriptor, size: size)
                        } else {
                            font = UIFont.italicSystemFont(ofSize: size)
                        }
                    } else {
                        return UIFont.systemFont(ofSize: size, weight: weight.weight)
                    }
                case .serif:
                    if weight.isBold && traits.contains(.italic) {
                        font = UIFont(name: "Georgia-BoldItalic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if weight.isBold {
                        font = UIFont(name: "Georgia-Bold", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if traits.contains(.italic) {
                        font = UIFont(name: "Georgia-Italic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else {
                        font = UIFont(name: "Georgia", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    }
                case .monospace:
                    if weight.isBold && traits.contains(.italic) {
                        font = UIFont(name: "Menlo-BoldItalic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if weight.isBold {
                        font = UIFont(name: "Menlo-Bold", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if traits.contains(.italic) {
                        font = UIFont(name: "Menlo-Italic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else {
                        font = UIFont(name: "Menlo", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    }
                case .camera:
                    func encodeText(string: String, key: Int16) -> String {
                        let nsString = string as NSString
                        let result = NSMutableString()
                        for i in 0 ..< nsString.length {
                            var c: unichar = nsString.character(at: i)
                            c = unichar(Int16(c) + key)
                            result.append(NSString(characters: &c, length: 1) as String)
                        }
                        return result as String
                    }
                    if case .semibold = weight {
                        font = UIFont(name: encodeText(string: "TGDbnfsb.Tfnjcpme", key: -1), size: size) ?? UIFont.systemFont(ofSize: size, weight: weight.weight)
                    } else {
                        font = UIFont(name: encodeText(string: "TGDbnfsb.Sfhvmbs", key: -1), size: size) ?? UIFont.systemFont(ofSize: size, weight: weight.weight)
                    }
            }
            
            self.cache.set(font, key: key, revision: snapshot.revision)
            
            return font
        }
    }
    
    // MARK: Regram — most interface text uses these convenience factories rather than `with`.
    private static func customInterfaceFont(_ size: CGFloat, weight: Weight = .regular, traits: Traits = []) -> UIFont? {
        let snapshot = RGSimpleSettings.shared.fontConfigurationSnapshot
        guard snapshot.usesInterface else { return nil }
        return self.with(size: size, weight: weight, traits: traits, snapshot: snapshot)
    }

    public static func regular(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .regular, traits: []) { return font }
        return UIFont.systemFont(ofSize: size)
    }
    
    public static func medium(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .medium, traits: []) { return font }
        return UIFont.systemFont(ofSize: size, weight: UIFont.Weight.medium)
    }
    
    public static func semibold(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .semibold, traits: []) { return font }
        return UIFont.systemFont(ofSize: size, weight: UIFont.Weight.semibold)
    }
    
    public static func bold(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .bold, traits: []) { return font }
        if #available(iOS 8.2, *) {
            return UIFont.boldSystemFont(ofSize: size)
        } else {
            return CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil)
        }
    }
    
    public static func heavy(_ size: CGFloat) -> UIFont {
        return self.with(size: size, design: .regular, weight: .heavy, traits: [])
    }
    
    public static func light(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .light, traits: []) { return font }
        return UIFont.systemFont(ofSize: size, weight: UIFont.Weight.light)
    }
    
    public static func semiboldItalic(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .semibold, traits: .italic) { return font }
        if let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]) {
            return UIFont(descriptor: descriptor, size: size)
        } else {
            return UIFont.italicSystemFont(ofSize: size)
        }
    }
    
    public static func mediumItalic(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .medium, traits: .italic) { return font }
        if let descriptor = UIFont.systemFont(ofSize: size, weight: .medium).fontDescriptor.withSymbolicTraits([.traitItalic]) {
            return UIFont(descriptor: descriptor, size: size)
        } else {
            return UIFont.italicSystemFont(ofSize: size)
        }
    }
    
    public static func monospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-Regular", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func semiboldMonospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-Bold", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func italicMonospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-Italic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func semiboldItalicMonospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-BoldItalic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func italic(_ size: CGFloat) -> UIFont {
        if let font = self.customInterfaceFont(size, weight: .regular, traits: .italic) { return font }
        return UIFont.italicSystemFont(ofSize: size)
    }
}

public extension NSAttributedString {
    convenience init(string: String, font: UIFont? = nil, textColor: UIColor = UIColor.black, paragraphAlignment: NSTextAlignment? = nil) {
        var attributes: [NSAttributedString.Key: AnyObject] = [:]
        if let font = font {
            attributes[NSAttributedString.Key.font] = font
        }
        attributes[NSAttributedString.Key.foregroundColor] = textColor
        if let paragraphAlignment = paragraphAlignment {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = paragraphAlignment
            attributes[NSAttributedString.Key.paragraphStyle] = paragraphStyle
        }
        self.init(string: string, attributes: attributes)
    }
}
