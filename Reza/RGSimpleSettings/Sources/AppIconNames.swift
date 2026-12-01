import Foundation

// MARK: Regram
public enum RGAppIconNames {
    public static let primaryName = "RGCatFluffyMint"
    public static let alternateName = "RGGathering"
    public static let alternateNames = [
        "RGCatFluffySky",
        "RGCatFluffyNight",
        "RGCatSitOrange",
        "RGCatSitSilver",
        "RGCatSitBlack",
        "RGCatSitCalico",
        "RGCatSitMidnight",
        "RGCatLoafCalico",
        "RGCatLoafSiamese",
        "RGCatLoafWhite",
        "RGCatLoafOrange",
        "RGCatLoafBlack",
        "RGCatOrange",
        "RGCatCalico",
        "RGCatSiamese",
        "RGCatTuxedo",
        "RGConversation",
        "RGAzure",
        "RGIris",
        "RGMint",
        alternateName,
        "RGAmber",
        "RGNebula",
        "RGJade",
        "RGClassic",
        "RGXChat",
        "RGTelegram"
    ]
    public static let allNames = [primaryName] + alternateNames

    private static let titleNames = [
        primaryName: "fluffyGingerMint",
        "RGCatFluffySky": "fluffyGingerSky",
        "RGCatFluffyNight": "fluffyGingerNight",
        "RGCatSitOrange": "sitOrange",
        "RGCatSitSilver": "sitSilver",
        "RGCatSitBlack": "sitBlack",
        "RGCatSitCalico": "sitCalico",
        "RGCatSitMidnight": "sitMidnight",
        "RGCatLoafCalico": "loafCalico",
        "RGCatLoafSiamese": "loafSiamese",
        "RGCatLoafWhite": "loafWhite",
        "RGCatLoafOrange": "loafOrange",
        "RGCatLoafBlack": "loafBlack",
        "RGCatOrange": "orangeTabby",
        "RGCatCalico": "calico",
        "RGCatSiamese": "siamese",
        "RGCatTuxedo": "tuxedo",
        "RGConversation": "conversation",
        "RGAzure": "azure",
        "RGIris": "iris",
        "RGMint": "mint",
        alternateName: "gathering",
        "RGAmber": "amber",
        "RGNebula": "nebula",
        "RGJade": "jade",
        "RGClassic": "classic",
        "RGXChat": "xchat",
        "RGTelegram": "telegram"
    ]
    public static func titleKey(_ name: String) -> String { "AppIcon.Name." + (titleNames[name] ?? "fluffyGingerMint") }

    /// UIKit represents the primary icon with nil. Retired artwork falls back to it.
    public static func canonicalName(_ name: String?) -> String? {
        name.flatMap { alternateNames.contains($0) ? $0 : nil }
    }

    public static func isRetiredSystemName(_ name: String?) -> Bool {
        guard let name else { return false }
        return !alternateNames.contains(name)
    }

    public static func previewName(_ name: String?) -> String {
        (canonicalName(name) ?? primaryName) + "Preview"
    }
}

public enum RGAppBadgeNames {
    public static let defaultName = "RGRezaBadge"
    public static let alternateName = "RGGatheringBadge"
    static let legacyHiddenName = "hidden"
    public static let allNames = [defaultName, "RGConversationBadge", "RGAzureBadge", "RGIrisBadge", "RGMintBadge", alternateName, "RGAmberBadge", "RGNebulaBadge", "RGJadeBadge", "RegramAppBadge", "ZhiqiuAppBadge"]

    public static func titleKey(_ name: String) -> String {
        let style = canonicalName(name)
        let title = style.hasSuffix("AppBadge") ? style.dropLast("AppBadge".count) : style.dropFirst(2).dropLast("Badge".count)
        return "AppBadge.Name." + title.lowercased()
    }

    /// Empty preferences, removed artwork and old backups all resolve to current artwork.
    public static func canonicalName(_ name: String) -> String {
        allNames.contains(name) ? name : defaultName
    }
}
