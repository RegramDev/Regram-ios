import Foundation

private let catalogTranslations = Dictionary(uniqueKeysWithValues: ["en", "zh-hans", "zh-hant"].map { language in
    let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(language + ".lproj/RGLocalizable.strings")
    return (language, NSDictionary(contentsOf: url) as? [String: String] ?? [:])
})

extension String {
    func i18n(_ language: String) -> String {
        catalogTranslations[language.lowercased()]?[self] ?? self
    }
}

@main struct SettingsCatalogTests {
    static func main() {
        assert(Set(RGSettingsCatalog.entries.map(\.id)).count == RGSettingsCatalog.entries.count)
        for language in ["en", "zh-hans", "zh-hant"] {
            for entry in RGSettingsCatalog.entries {
                assert(entry.titleKey.i18n(language) != entry.titleKey, "Missing title: \(entry.titleKey) / \(language)")
                assert(entry.pageTitleKey.i18n(language) != entry.pageTitleKey, "Missing page title: \(entry.pageTitleKey)")
                let restored = RGSettingsDestination.parse(entry.destination.url, appSpecificScheme: "fixture-app")
                assert(restored == entry.destination, "Every search result must round-trip through its copied URL")
            }
        }
        func contains(_ query: String, _ page: String, _ item: String) -> Bool {
            RGSettingsCatalog.results(query: query, language: "zh-hans").contains { $0.destination.page == page && $0.destination.item == item }
        }
        assert(contains("本地星币", "localGifts", "balance"))
        assert(contains("本地礼物", "localGifts", "enabled"))
        for retired in ["catalog", "owned"] {
            assert(RGSettingsDestination(page: "localGifts", item: retired) == RGSettingsDestination(page: "localGifts", item: "balance"))
            assert(!RGSettingsCatalog.entries.contains { $0.destination.page == "localGifts" && $0.destination.item == retired })
        }
        assert(RGSettingsDestination.parse(URL(string: "tg://rg/settings?page=localGifts&item=enabled")!, appSpecificScheme: "fixture-app") == RGSettingsDestination(page: "localGifts", item: "enabled"))
        assert(contains("本地会员", "localGifts", "localPremium"))
        assert(contains("修改手机号", "localGifts", "phone"))
        assert(contains("TON", "localGifts", "tonBalance"))
        assert(contains("本地评级", "localGifts", "rating"))
        assert(contains("低信用度", "localGifts", "rating"))
        assert(contains("TON 资料卡", "localGifts", "walletCard"))
        assert(RGSettingsDestination(page: "pro.tools", item: "localPremium") == RGSettingsDestination(page: "localGifts", item: "localPremium"))
        assert(RGSettingsDestination(page: "pro.privacy", item: "localPremium") == RGSettingsDestination(page: "localGifts", item: "localPremium"))
        assert(RGSettingsDestination(page: "pro.tools", item: "localGifts") == RGSettingsDestination(page: "localGifts"))
        assert(contains("温度", "llm", "temperature"))
        assert(contains("OpenAI 模型", "llm", "model"))
        assert(RGSettingsCatalog.results(query: "温度", language: "zh-hans").allSatisfy { $0.destination.item == "temperature" })
        assert(contains("复读", "settings.messageActions", "messageDoubleTapAction"))
        assert(contains("机器人", "antiFeatures", "antiRevokeIgnoreBots"))
        assert(RGSettingsCatalog.results(query: "bot", language: "en").contains { $0.destination.item == "antiRevokeIgnoreBots" })
        assert(contains("照片 上传", "settings.photos", "outgoingPhotoQuality"))
        assert(contains("分隔线", "settings.chatList", "hideChatListSeparators"))
        assert(contains("检查更新", "updates", "check"))
        assert(contains("AltStore", "updates", "altStoreSource"))
        assert(contains("一键退群", "pro.tools", "inactiveChats"))
        assert(RGSettingsDestination.parse(URL(string: "tg://rg/settings?page=inactiveChats")!, appSpecificScheme: "fixture-app") == RGSettingsDestination(page: "inactiveChats"))
        assert(contains("感叹号", "pro.notifications", "hideTabBarPermissionWarnings"))
        assert(contains("权限", "pro.notifications", "hideTabBarPermissionWarnings"))
        assert(contains("实验性通知恢复", "pro.notifications", "notificationRecoveryExperiment"))
        assert(contains("encrypted notification", "pro.notifications", "notificationRecoveryExperiment"))
        assert(RGSettingsDestination.parse(URL(string: "tg://rg/settings?page=pro.notifications&item=notificationRecoveryExperiment")!, appSpecificScheme: "fixture-app") == RGSettingsDestination(page: "pro.notifications", item: "notificationRecoveryExperiment"))
        assert(RGSettingsCatalog.entries.filter { $0.destination.item == "notificationRecoveryExperiment" }.count == 1)
        assert(RGSettingsDestination(page: "settings.privacy", item: "hideTabBarPermissionWarnings") == RGSettingsDestination(page: "pro.notifications", item: "hideTabBarPermissionWarnings"))
        assert(RGSettingsCatalog.entries.filter { $0.destination.item == "hideTabBarPermissionWarnings" }.count == 1)
        assert(contains("DC1", "datacenters", "start"))
        for retired in ["bottomSearch", "searchMode", "labels", "height", "external", "layout"] {
            assert(RGSettingsDestination(page: "bottomBar", item: retired) == RGSettingsDestination(page: "bottomBar", item: "visibility"))
        }
        assert(contains("自动宽度", "bottomBar", "automaticWidth"))
        assert(contains("底栏宽度", "bottomBar", "width"))
        assert(contains("底栏 联系人", "bottomBar", "visibility"))
        assert(contains("底栏 通话", "bottomBar", "visibility"))
        assert(RGSettingsDestination(page: "bottomBar", item: "visibility")!.url.absoluteString == "tg://rg/settings?page=bottomBar&item=visibility")
        assert(rgSettingsSearchLink(itemId: "reza/settings.folders:allChatsHidden") == "tg://rg/settings?page=settings.folders&item=allChatsHidden")
        assert(rgSettingsSearchLink(itemId: "reza") == "tg://rg/settings?page=pro.home")
        assert(rgSettingsSearchLink(itemId: "privacy") == "tg://settings/privacy")
        assert(contains("半透明", "revokedMarker", "dimMessages"))
        assert(RGSettingsCatalog.results(query: "书签", language: "zh-hans").isEmpty, "Bookmarks belong on outer Settings, not the Pro catalog")
        assert(contains("总结", "pro.messages", "summarySettings"))
        assert(contains("定向屏蔽", "pro.privacy", "groupHiddenMembers"))
        assert(contains("特别提醒", "pro.notifications", "groupReminders"))
        assert(contains("DoH", "networkPolicy", "enabled"))
        assert(RGSettingsCatalog.results(query: "色调", language: "zh-hans").isEmpty)
        assert(RGSettingsDestination(page: "settings.appearance", item: "liquidGlassTintPercent") == RGSettingsDestination(page: "bottomBar"))
        assert(RGSettingsDestination(page: "settings.folders", item: "rememberLastFolder") == RGSettingsDestination(page: "settings.folders", item: "startupFolder"))
        assert(RGSettingsDestination(page: "settings.chatList", item: "disableChatSwipeOptions") == RGSettingsDestination(page: "settings.chatList", item: "chatListSwipeAction"))
        assert(RGSettingsDestination(page: "pro.messages", item: "inputToolbar") == RGSettingsDestination(page: "pro.input", item: "inputToolbar"))
        for item in [nil, "mode", "specific"] as [String?] {
            assert(RGSettingsDestination(page: "startupFolder", item: item) == RGSettingsDestination(page: "settings.folders", item: "startupFolder"))
        }
        assert(contains("指定分组", "settings.folders", "startupFolder"))
        assert(RGSettingsCatalog.entries.filter { $0.destination.item == "startupFolder" }.count == 1)
        assert(contains("DNS", "networkPolicy", "test"))
        assert(contains("总结", "summary", "enabled"))
        assert(contains("盘古", "pro.input", "panguSpacing"))
        assert(contains("一键三连", "settings.messageActions", "autoSelectDeleteModerationActions"))
        assert(contains("隐藏消息转发按钮", "settings.messageActions", "hideMessageForwardButton"))
        assert(RGSettingsDestination(page: "settings.input", item: "enablePanguOnEditing") == RGSettingsDestination(page: "pro.input", item: "enablePanguOnEditing"))
        assert(RGSettingsDestination(page: "settings.input", item: "enablePanguOnReceiving") == RGSettingsDestination(page: "pro.input", item: "enablePanguOnReceiving"))
        assert(RGSettingsDestination(page: "settings.messageActions", item: "autoInlineBotEnabled") == RGSettingsDestination(page: "inlineBots", item: "enabled"))
        let panguItems = Set(["panguSpacing", "enablePanguOnEditing", "enablePanguOnReceiving"])
        let groupedPangu = RGSettingsCatalog.entries.filter { panguItems.contains($0.destination.item ?? "") && $0.destination.page != "chatPreferences" }
        assert(groupedPangu.count == 3 && groupedPangu.allSatisfy { $0.destination.page == "pro.input" })
        for retired in ["chatToolsEnabled", "chatSearchFieldAtBottom", "bottomUpChatSearchResults"] {
            assert(RGSettingsDestination(page: "settings.messageActions", item: retired) == nil)
            assert(!RGSettingsCatalog.entries.contains { $0.destination.item == retired })
        }
        assert(contains("上传", "settings.transfer", "uploadSpeedBoost"))
        assert(RGSettingsDestination(page: "pro.messages", item: "panguSpacing") == RGSettingsDestination(page: "pro.input", item: "panguSpacing"))
        assert(RGSettingsDestination(page: "settings.app", item: "enableVoipTcp") == RGSettingsDestination(page: "settings.transfer", item: "enableVoipTcp"))
        assert(RGSettingsDestination(page: "diagnostics", item: "datacenters") == RGSettingsDestination(page: "datacenters", item: "start"))
        assert(contains("字体", "fonts", "latin"))
        assert(contains("灵动岛", "updates", "liveActivity"))
        assert(contains("双向", "settings.profiles", "showMutualContact"))
        assert(RGSettingsCatalog.results(query: "mutual", language: "en").contains { $0.destination.page == "settings.profiles" && $0.destination.item == "showMutualContact" })
        assert(RGSettingsCatalog.results(query: "   ", language: "en").isEmpty)
        assert(RGSettingsCatalog.results(query: "unrecognized setting xyz", language: "en").isEmpty)
        for url in ["https://rg/settings?page=pro.privacy", "tg://user:secret@rg/settings?page=llm", "tg://rg/settings?page=llm&page=updates", "tg://rg/settings?page=unknown", "tg://rg/settings?page=llm&item=../apiKey", "tg://rg/settings?page=llm&apiKey=secret", "tg://rg/settings?page=llm#value", "tg://rg/settings?page=llm&item="] {
            assert(RGSettingsDestination.parse(URL(string: url)!, appSpecificScheme: "fixture-app") == nil, url)
        }
        for url in ["reza://settings?page=llm&item=model", "regram://settings?page=llm&item=model", "tg://rg/settings?page=llm&item=model", "RG://settings?page=llm&item=model", "fixture-app://rg/settings?page=llm&item=model"] {
            assert(RGSettingsDestination.parse(URL(string: url)!, appSpecificScheme: "fixture-app") == RGSettingsDestination(page: "llm", item: "model"))
        }
        for url in ["tg://sg/settings?page=llm", "sg://settings?page=llm", "sg://rg/settings?page=llm"] {
            assert(RGSettingsDestination.parse(URL(string: url)!, appSpecificScheme: "sg") == nil, url)
        }
        print("Settings catalog checks passed: global leaf search, locale coverage, stable unique destinations, URL round-trips and invalid links")
    }
}
