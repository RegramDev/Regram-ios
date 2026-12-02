// MARK: Regram — settings for the upstream Telegram tab bar.
import Foundation

public enum RGBottomBarItemId: String, CaseIterable, Hashable {
    case contacts
    case calls
    case chats
    case settings
    case search

    public var isNavigationItem: Bool {
        switch self {
        case .contacts, .calls, .chats, .settings:
            return true
        case .search:
            return false
        }
    }
}

public enum RGBottomBarWidthMode: String {
    case full
    case adaptive
}

public enum RGBottomBarHeight: Int, CaseIterable {
    case regular = 64
    case compact = 52

    public var points: CGFloat {
        return CGFloat(self.rawValue)
    }
}

public enum RGBottomBarSlotMode: String {
    case visibleOnly
    case preserveHidden
}

public enum RGBottomBarAlignment: String {
    case spaceBetween
    case leftCenter
    case center = "overallCenter"

    init?(storedValue: String) {
        switch storedValue {
        case "left":
            self = .spaceBetween
        case "center":
            self = .leftCenter
        default:
            self.init(rawValue: storedValue)
        }
    }
}

public enum RGBottomBarSearchMode: String {
    case button
    case bar
    case hidden
}

public struct RGBottomBarSettings: Equatable {
    public static let defaultBottomItems: [RGBottomBarItemId] = [.contacts, .calls, .chats, .settings]
    public static let minimumVisibleNonSearchBottomItems = 2

    public var automaticWidth: Bool
    public var isBottomBarVisible: Bool
    public var bottomItems: [RGBottomBarItemId]
    public var externalItem: RGBottomBarItemId?
    public var hiddenItems: Set<RGBottomBarItemId>
    public var topSearchVisible: Bool
    public var showLabels: Bool
    public var height: RGBottomBarHeight
    public var widthMode: RGBottomBarWidthMode
    public var slotMode: RGBottomBarSlotMode
    public var buttonWidthFillRatio: Int32
    public var alignment: RGBottomBarAlignment
    public var searchMode: RGBottomBarSearchMode

    public init(
        automaticWidth: Bool = true,
        isBottomBarVisible: Bool = true,
        bottomItems: [RGBottomBarItemId] = RGBottomBarSettings.defaultBottomItems,
        externalItem: RGBottomBarItemId? = nil,
        hiddenItems: Set<RGBottomBarItemId> = [],
        topSearchVisible: Bool = true,
        showLabels: Bool = true,
        height: RGBottomBarHeight = .regular,
        widthMode: RGBottomBarWidthMode = .full,
        slotMode: RGBottomBarSlotMode = .visibleOnly,
        buttonWidthFillRatio: Int32 = 100,
        alignment: RGBottomBarAlignment = .center,
        searchMode: RGBottomBarSearchMode = .hidden
    ) {
        self.automaticWidth = automaticWidth
        self.isBottomBarVisible = isBottomBarVisible
        self.bottomItems = bottomItems
        self.externalItem = externalItem
        self.hiddenItems = hiddenItems
        self.topSearchVisible = topSearchVisible
        self.showLabels = showLabels
        self.height = height
        self.widthMode = widthMode
        self.slotMode = slotMode
        self.buttonWidthFillRatio = buttonWidthFillRatio
        self.alignment = alignment
        self.searchMode = searchMode
        self.normalize()
    }

    public var visibleBottomItems: [RGBottomBarItemId] {
        guard self.isBottomBarVisible else {
            return []
        }
        return self.activeBottomItems
    }

    public var visibleNavigationItems: [RGBottomBarItemId] {
        guard self.isBottomBarVisible else { return [] }
        var result = self.visibleBottomItems.filter(\.isNavigationItem)
        if let externalItem = self.externalItem, externalItem.isNavigationItem, !self.hiddenItems.contains(externalItem) {
            result.append(externalItem)
        }
        return result
    }

    public func isVisible(_ item: RGBottomBarItemId) -> Bool {
        if item == .search { return false }
        if self.hiddenItems.contains(item) {
            return false
        }
        return self.bottomItems.contains(item) || self.externalItem == item
    }

    public var hiddenOrAvailableItems: [RGBottomBarItemId] {
        let navigationItems = RGBottomBarItemId.allCases.filter(\.isNavigationItem)
        let hiddenItems = navigationItems.filter { self.hiddenItems.contains($0) }
        let availableItems = navigationItems.filter { item in
            !self.hiddenItems.contains(item) && !self.isVisible(item)
        }
        return hiddenItems + availableItems
    }

    public func canHide(_ item: RGBottomBarItemId) -> Bool {
        return item != .chats && item != .settings
    }

    public mutating func toggleHidden(_ item: RGBottomBarItemId) {
        if item == .search {
            self.setSearchMode(.hidden)
            return
        }
        if self.hiddenItems.contains(item) {
            self.show(item)
        } else {
            self.hide(item)
            return
        }
        self.normalize()
    }

    public mutating func hide(_ item: RGBottomBarItemId) {
        guard self.canHide(item) else {
            return
        }
        if !self.hiddenItems.contains(item) {
            self.hiddenItems.insert(item)
        }
        if item == .search {
            self.searchMode = .hidden
        }
        // Visibility keeps the saved order and external slot, so enabling restores the same placement.
        self.normalize()
    }

    public mutating func show(_ item: RGBottomBarItemId) {
        if item == .search {
            self.setSearchMode(.hidden)
            return
        }
        self.hiddenItems.remove(item)
        if self.externalItem != item && !self.bottomItems.contains(item) {
            self.bottomItems.append(item)
        }
        self.normalize()
    }

    public mutating func setVisible(_ item: RGBottomBarItemId, visible: Bool) {
        if visible {
            self.show(item)
        } else {
            self.hide(item)
        }
    }

    public mutating func moveBottomItem(from sourceIndex: Int, to targetIndex: Int) {
        // MARK: Regram — bottom bar customization is visibility-only; keep Telegram's native tab order.
        self.normalize()
    }

    public mutating func moveToExternal(_ item: RGBottomBarItemId) {
        // MARK: Regram — standalone external slot is retired; visibility-only customization keeps native tabs.
        if item.isNavigationItem {
            self.hiddenItems.remove(item)
        }
        self.normalize()
    }

    public mutating func moveToBottom(_ item: RGBottomBarItemId, at targetIndex: Int) {
        if item.isNavigationItem {
            self.hiddenItems.remove(item)
        }
        self.normalize()
    }

    public mutating func setSearchMode(_ mode: RGBottomBarSearchMode) {
        self.searchMode = .hidden
        self.hiddenItems.insert(.search)
        self.normalize()
    }

    public mutating func reset() {
        self = RGBottomBarSettings()
    }

    private mutating func normalize() {
        // MARK: Regram — keep Telegram's native order, height, and labels while supporting visibility and automatic/manual width.
        self.bottomItems = Self.defaultBottomItems
        self.externalItem = nil
        self.showLabels = true
        self.height = .regular
        self.buttonWidthFillRatio = max(0, min(100, self.buttonWidthFillRatio))
        self.widthMode = self.buttonWidthFillRatio >= 100 ? .full : .adaptive
        self.slotMode = self.buttonWidthFillRatio <= 0 ? .preserveHidden : .visibleOnly
        self.alignment = .center
        self.searchMode = .hidden
        self.hiddenItems = self.hiddenItems.filter { $0 == .contacts || $0 == .calls }
        self.hiddenItems.insert(.search)
    }

    private var activeBottomItems: [RGBottomBarItemId] {
        return self.bottomItems.filter { item in
            return !self.hiddenItems.contains(item) && self.externalItem != item
        }
    }
}

public extension RGBottomBarSettings {
    static let storageKey = "bottomBarLayout"

    static func load(from defaults: UserDefaults = .standard) -> RGBottomBarSettings {
        guard let values = defaults.dictionary(forKey: storageKey) as? [String: String] else {
            let showLabels = defaults.object(forKey: "showTabNames") as? Bool ?? true
            let legacyPercent = (defaults.object(forKey: "tabBarWidthPercent") as? NSNumber)?.int32Value ?? 0
            return RGBottomBarSettings(
                automaticWidth: legacyPercent <= 0,
                isBottomBarVisible: !defaults.bool(forKey: "hideTabBar"),
                showLabels: showLabels,
                height: showLabels ? .regular : .compact,
                buttonWidthFillRatio: legacyPercent > 0 ? min(100, max(50, legacyPercent)) : 100
            )
        }
        return RGBottomBarSettings(storedValues: values)
    }

    init(storedValues values: [String: String]) {
        let showLabels = values["labels"] != "false"
        // Older layouts derived their height from label visibility.
        let height = values["height"].flatMap(Int.init).flatMap(RGBottomBarHeight.init(rawValue:)) ?? (showLabels ? .regular : .compact)
        self.init(
            automaticWidth: values["automaticWidth"] != "false",
            isBottomBarVisible: values["visible"] != "false",
            bottomItems: (values["items"] ?? "").split(separator: ",").compactMap { RGBottomBarItemId(rawValue: String($0)) },
            externalItem: values["external"].flatMap(RGBottomBarItemId.init(rawValue:)),
            hiddenItems: Set((values["hidden"] ?? "").split(separator: ",").compactMap { RGBottomBarItemId(rawValue: String($0)) }),
            topSearchVisible: values["topSearch"] != "false",
            showLabels: showLabels,
            height: height,
            widthMode: values["width"].flatMap(RGBottomBarWidthMode.init(rawValue:)) ?? .full,
            slotMode: values["slots"].flatMap(RGBottomBarSlotMode.init(rawValue:)) ?? .visibleOnly,
            buttonWidthFillRatio: values["fill"].flatMap(Int32.init) ?? 100,
            alignment: values["alignment"].flatMap(RGBottomBarAlignment.init(rawValue:)) ?? .center,
            searchMode: values["search"].flatMap(RGBottomBarSearchMode.init(rawValue:)) ?? .hidden
        )
    }

    var storedValues: [String: String] {
        var value = self
        value.normalize()
        return [
            "automaticWidth": String(value.automaticWidth), "visible": String(value.isBottomBarVisible), "items": value.bottomItems.map(\.rawValue).joined(separator: ","),
            "external": value.externalItem?.rawValue ?? "", "hidden": RGBottomBarItemId.allCases.filter { value.hiddenItems.contains($0) }.map(\.rawValue).joined(separator: ","),
            "topSearch": String(value.topSearchVisible), "labels": String(value.showLabels),
            "height": String(value.height.rawValue),
            "width": value.widthMode.rawValue, "slots": value.slotMode.rawValue, "fill": String(value.buttonWidthFillRatio),
            "alignment": value.alignment.rawValue, "search": value.searchMode.rawValue
        ]
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(self.storedValues, forKey: Self.storageKey)
    }
}
