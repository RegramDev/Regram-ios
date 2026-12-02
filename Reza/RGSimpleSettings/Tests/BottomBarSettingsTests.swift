import Foundation

@main struct BottomBarSettingsTests {
    static func main() {
        let suite = "regram.layout.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "hideTabBar")
        defaults.set(false, forKey: "showTabNames")
        defaults.set(72, forKey: "tabBarWidthPercent")
        var settings = RGBottomBarSettings.load(from: defaults)
        // Legacy hideTabBar and explicit manual tabBarWidthPercent are preserved, while labels/height/order normalize to native defaults.
        assert(!settings.automaticWidth && !settings.isBottomBarVisible && settings.showLabels)
        assert(settings.height == .regular && settings.buttonWidthFillRatio == 72 && settings.externalItem == nil)
        settings.automaticWidth = true
        settings.buttonWidthFillRatio = 100
        settings.isBottomBarVisible = true
        settings.moveBottomItem(from: 0, to: 3)
        assert(settings.visibleBottomItems == RGBottomBarSettings.defaultBottomItems)
        settings.hide(.calls)
        assert(!settings.isVisible(.calls) && settings.visibleBottomItems == [.contacts, .chats, .settings])
        for required in [RGBottomBarItemId.chats, .settings] {
            assert(!settings.canHide(required))
            settings.hide(required); settings.toggleHidden(required)
            assert(settings.isVisible(required))
        }
        assert(!settings.isVisible(.search) && settings.externalItem == nil)
        settings.setSearchMode(.button)
        assert(!settings.isVisible(.search) && settings.externalItem == nil && !settings.visibleBottomItems.contains(.search))
        assert(settings.visibleNavigationItems == [.contacts, .chats, .settings])
        settings.setSearchMode(.hidden)
        settings.moveToExternal(.settings)
        assert(settings.externalItem == nil && settings.isVisible(.settings))
        settings.isBottomBarVisible = false
        assert(settings.visibleNavigationItems.isEmpty)
        settings.isBottomBarVisible = true
        settings.topSearchVisible = false
        settings.save(to: defaults)
        assert(RGBottomBarSettings.load(from: defaults) == settings)
        let previous = defaults.dictionary(forKey: RGBottomBarSettings.storageKey) as! [String: String]
        var legacy = previous
        legacy.removeValue(forKey: "automaticWidth")
        legacy.removeValue(forKey: "height")
        legacy["labels"] = "false"
        legacy["hidden"] = "chats,settings,contacts,calls"
        legacy["items"] = "settings,chats"
        legacy["external"] = "contacts"
        legacy["alignment"] = "spaceBetween"
        defaults.set(legacy, forKey: RGBottomBarSettings.storageKey)
        let restored = RGBottomBarSettings.load(from: defaults)
        assert(restored.automaticWidth && restored.alignment == .center && restored.showLabels && restored.height == .regular && restored.externalItem == nil)
        assert(restored.isVisible(.chats) && restored.isVisible(.settings))
        assert(restored.visibleBottomItems == [.chats, .settings])
        assert(restored.visibleNavigationItems.count == 2)
        assert(RGBottomBarSettings().height == .regular)
        assert(RGBottomBarSettings(storedValues: ["labels": "true"]).height == .regular)
        assert(RGBottomBarSettings(storedValues: ["labels": "false", "height": "52"]).height == .regular)
        let invalid = RGBottomBarSettings(bottomItems: [.calls, .calls, .search], hiddenItems: [.contacts, .settings], buttonWidthFillRatio: 200)
        assert(invalid.bottomItems == RGBottomBarSettings.defaultBottomItems)
        assert(!invalid.bottomItems.contains(.search) && invalid.visibleBottomItems == [.calls, .chats, .settings])
        assert(invalid.buttonWidthFillRatio == 100)
        let onlyRequired = RGBottomBarSettings(hiddenItems: Set(RGBottomBarItemId.allCases))
        assert(onlyRequired.visibleBottomItems == [.chats, .settings])

        // Bottom-bar search button and standalone slot are retired: legacy preferences migrate cleanly on load.
        assert(RGBottomBarSettings().externalItem == nil && !RGBottomBarSettings().isVisible(.search))
        assert(!RGBottomBarItemId.search.isNavigationItem)
        for mode in [RGBottomBarSearchMode.button, .bar] {
            defaults.set(["items": "chats,settings", "external": "search", "search": mode.rawValue, "hidden": "contacts,calls"], forKey: RGBottomBarSettings.storageKey)
            let migrated = RGBottomBarSettings.load(from: defaults)
            assert(migrated.externalItem == nil && migrated.visibleBottomItems == [.chats, .settings] && !migrated.isVisible(.search))
            migrated.save(to: defaults)
            assert(RGBottomBarSettings.load(from: defaults) == migrated)
            let serialized = defaults.dictionary(forKey: RGBottomBarSettings.storageKey) as! [String: String]
            assert(serialized["external"] == "" && serialized["search"] == "hidden" && migrated.visibleBottomItems == [.chats, .settings])
        }
        defaults.set(["items": "chats,settings", "hidden": "contacts,calls"], forKey: RGBottomBarSettings.storageKey)
        assert(!RGBottomBarSettings.load(from: defaults).isVisible(.search))
        let legacySearch = RGBottomBarSettings(bottomItems: [.search, .chats, .settings], searchMode: .button)
        assert(!legacySearch.isVisible(.search) && !legacySearch.visibleBottomItems.contains(.search) && legacySearch.externalItem == nil)
        let hiddenSearch = RGBottomBarSettings(bottomItems: [.search, .chats, .settings], externalItem: .search, hiddenItems: [.search], searchMode: .button)
        assert(!hiddenSearch.isVisible(.search) && hiddenSearch.externalItem == nil)

        // Toggling contacts and calls preserves native order regardless of toggle sequence or restart.
        for shownFirst: RGBottomBarItemId in [.contacts, .calls] {
            var layout = RGBottomBarSettings()
            layout.hide(.contacts); layout.hide(.calls)
            layout.save(to: defaults)
            layout = RGBottomBarSettings.load(from: defaults)
            assert(layout.visibleBottomItems == [.chats, .settings])
            layout.show(shownFirst)
            layout.show(shownFirst == .contacts ? .calls : .contacts)
            assert(layout.visibleBottomItems == RGBottomBarSettings.defaultBottomItems)
            for _ in 0..<20 {
                layout.toggleHidden(.contacts); layout.toggleHidden(.calls)
                layout.toggleHidden(.calls); layout.toggleHidden(.contacts)
                layout.setSearchMode(.button); layout.setSearchMode(.hidden)
                assert(layout.visibleBottomItems == RGBottomBarSettings.defaultBottomItems && Set(layout.visibleNavigationItems).count == 4)
            }
        }
        // Retired mutators cannot create external slots, custom order, or search tabs.
        for item in RGBottomBarItemId.allCases where item.isNavigationItem {
            var layout = RGBottomBarSettings()
            layout.moveToExternal(item)
            assert(layout.externalItem == nil && layout.visibleBottomItems == RGBottomBarSettings.defaultBottomItems)
            layout.setVisible(.search, visible: true)
            assert(!layout.isVisible(.search) && !layout.visibleBottomItems.contains(.search))
            layout.moveToBottom(.search, at: 0)
            assert(!layout.isVisible(.search) && layout.externalItem == nil)
            layout.topSearchVisible = false
            layout.save(to: defaults)
            assert(RGBottomBarSettings.load(from: defaults) == layout)
            layout.isBottomBarVisible = false
            assert(layout.visibleBottomItems.isEmpty && layout.visibleNavigationItems.isEmpty)
            layout.isBottomBarVisible = true
            layout.toggleHidden(.search)
            assert(!layout.isVisible(.search) && layout.externalItem == nil)
            layout.setSearchMode(.bar)
            assert(layout.searchMode == .hidden && !layout.isVisible(.search))
            layout.reset()
            assert(layout == RGBottomBarSettings())
        }
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 2, percent: 0) == 184)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 3, percent: 0) == 232)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 2, percent: 0, naturalItemWidths: [100, 120]) == 184)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 2, percent: 0, searchButtonWidth: 64, naturalItemWidths: [64, 90]) == 240)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 320, itemCount: 4, percent: 0, naturalItemWidths: [120, 120, 120, 120]) == 264)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 2, percent: 80, naturalItemWidths: [64, 64]) == 288)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 800, itemCount: 5, percent: 100) == 500)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 500, itemCount: 2, percent: 0) == 500.0 / 1.5 - 56)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 4, percent: 0) == 304)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 2, percent: 0, naturalItemWidths: [180, 140]) == 184)
        for containerWidth in [280.0, 320.0, 390.0, 1024.0] {
            for count in 2...4 {
                for percent: Int32 in [0, 50, 80, 100] {
                    let width = RGTabBarLayoutPolicy.width(containerWidth: containerWidth, itemCount: count, percent: percent, searchButtonWidth: 72)
                    assert(width <= min(containerWidth, RGTabBarLayoutPolicy.maximumWidth))
                    assert(width - 72 >= Double(count) * RGTabBarLayoutPolicy.minimumItemWidth + 8)
                }
            }
        }
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 2, percent: 0, searchButtonWidth: 72, searchActive: true) == 360)
        assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 2, percent: 0, searchButtonWidth: 72) < RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: 3, percent: 0, searchButtonWidth: 72))
        // Swiftgram automatic geometry, both with labels and with icon-only tabs.
        for (count, withSearch, withoutSearch) in [(2, 240.0, 184.0), (3, 288.0, 232.0), (4, 360.0, 304.0)] {
            for widths in [Array(repeating: 64.0, count: count), Array(repeating: 96.0, count: count)] {
                assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: count, percent: 0, searchButtonWidth: 72, naturalItemWidths: widths) == withSearch)
                assert(RGTabBarLayoutPolicy.width(containerWidth: 360, itemCount: count, percent: 0, naturalItemWidths: widths) == withoutSearch)
            }
            for container in [320.0, 1024.0] {
                for reserved in [0.0, 72.0] {
                    let width = RGTabBarLayoutPolicy.width(containerWidth: container, itemCount: count, percent: 0, searchButtonWidth: reserved)
                    assert(width <= min(500, container))
                    assert(width - reserved - 8 >= Double(count) * 44)
                    assert(RGTabBarLayoutPolicy.width(containerWidth: container, itemCount: count, percent: 50, searchButtonWidth: reserved, searchActive: true) == min(500, container))
                }
            }
        }
        assert(RGDatacenterLocation.title(5) == "DC5 · Singapore")
        print("Bottom-bar checks passed: opt-in native search, legacy migration and standalone navigation preservation, top search independence, required tabs, legacy/backup recovery, automatic/manual width, centering and persistence")
    }
}
