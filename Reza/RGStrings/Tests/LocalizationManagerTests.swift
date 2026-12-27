import Foundation
final class RGLogger { static let shared = RGLogger(); func log(_ tag: String, _ message: String) {} }
func getAppBundle() -> Bundle { Bundle(path: CommandLine.arguments[1])! }

@main struct LocalizationManagerTests {
    static func main() {
        for locale in ["zh-hans", "ZH_Hans", "zh-CN", "zh-SG", "zh-hans-raw", "zh-hans-beta", "zhcncc", "classic-zh-cn"] {
            assert("Settings.ProCategory.media".i18n(locale) == "媒体与链接", locale)
        }
        for locale in ["zh-hant", "ZH_Hant", "zh-TW", "zh-HK", "zh-hant-beta", "taiwan", "hongkong"] {
            assert("Settings.ProCategory.media".i18n(locale) == "媒體與連結", locale)
        }
        assert("Settings.ProCategory.media".i18n("en-US") == "Media & Links")
        assert("Fixture.Format".i18n("en", args: "42", 7) == "42 / 7")
        assert(i18n("Fixture.Format", "en", "label", 9) == "label / 9")
        assert(RGLocalizationManager.shared.preferredLocale(primary: "zh-CN", secondary: "en") == "zh-hans")
        assert(RGLocalizationManager.shared.preferredLocale(primary: "zhcncc", secondary: nil) == "zh-hans")
        assert(RGLocalizationManager.shared.preferredLocale(primary: "ZH_TW", secondary: "en") == "zh-hant")
        assert(RGLocalizationManager.shared.preferredLocale(primary: "taiwan", secondary: nil) == "zh-hant")
        assert(RGLocalizationManager.shared.preferredLocale(primary: "unsupported-custom", secondary: "en") == "en")
        for language in ["en", "zh-hans", "zh-hant"] {
            for key in ["LocalPremium.Title", "LocalPremium.Notice", "AppUpdate.Title", "Settings.Translation.Backend.Notice", "Settings.Transcription.Backend.Notice", "Common.KnowWhatYouDo", "RG.BottomBarLayout.Footer", "Settings.Link.Copy"] {
                assert(key.i18n(language) != key)
            }
        }
        assert("LocalPremium.Title".i18n("zh-hans") == "本地会员")
        assert("AppUpdate.Title".i18n("zh-hant") == "Reza 更新")
        assert("Settings.CustomColors.Saturation.Notice".i18n("en").contains("0%"))

        // Issue #69: Report sheet prompts, options, sub-menus, and fallback behavior
        let issue69Pairs: [(String, String, String)] = [
            ("What is wrong with this user?", "此用户有什么问题？", "此使用者有什麼問題？"),
            ("WHAT IS WRONG WITH THIS USER?", "此用户有什么问题？", "此使用者有什麼問題？"),
            ("I don't like it", "我不喜欢", "我不喜歡"),
            ("I don\u{2019}t like it", "我不喜欢", "我不喜歡"),
            ("Child abuse", "虐待儿童", "虐待兒童"),
            ("Violence", "暴力", "暴力"),
            ("Illegal goods and services", "非法商品和服务", "非法商品與服務"),
            ("Illegal adult content", "非法成人内容", "非法成人內容"),
            ("Personal data", "个人数据", "個人資料"),
            ("Scam or fraud", "诈骗或欺诈", "詐騙或詐欺"),
            ("Copyright", "侵犯版权", "侵犯版權"),
            ("Spam", "垃圾信息", "垃圾訊息"),
            ("Other", "其他", "其他"),
            ("It's not illegal, but must be taken down", "虽不违法，但必须移除", "雖不違法，但必須移除"),
            ("What kind of illegal goods or services?", "涉及哪类非法商品或服务？", "涉及哪類非法商品或服務？"),
            ("Weapons", "武器", "武器"),
            ("Drugs", "毒品", "毒品"),
            ("Fake documents", "伪造证件", "偽造證件"),
            ("Counterfeit money", "假币", "偽鈔"),
            ("Phishing", "网络钓鱼", "網路釣魚"),
            ("Impersonation", "冒充他人", "冒充他人"),
            ("Profile photo", "头像照片", "大頭貼照"),
            ("What is wrong with this ad?", "此广告有什么问题？", "此廣告有什麼問題？"),
            ("Hide all ads", "隐藏所有广告", "隱藏所有廣告")
        ]
        for (source, expectedHans, expectedHant) in issue69Pairs {
            assert(rgLocalizedReportText(source, languageCode: "zh-hans") == expectedHans, "zh-hans mismatch for \(source)")
            assert(rgLocalizedReportText(source, languageCode: "zhcncc") == expectedHans, "zhcncc mismatch for \(source)")
            assert(rgLocalizedReportText(source, languageCode: "zh-hant") == expectedHant, "zh-hant mismatch for \(source)")
            assert(rgLocalizedReportText(source, languageCode: "taiwan") == expectedHant, "taiwan mismatch for \(source)")
            assert(rgLocalizedReportText(source, languageCode: "en") == source, "en should stay verbatim for \(source)")
            assert(rgLocalizedReportText(source, languageCode: "ja") == source, "untranslated locale should stay verbatim for \(source)")
        }
        // Non-English server strings and unknown future strings must pass through untouched
        assert(rgLocalizedReportText("举报用户", languageCode: "zh-hans") == "举报用户")
        assert(rgLocalizedReportText("Что не так с этим пользователем?", languageCode: "ru") == "Что не так с этим пользователем?")
        assert(rgLocalizedReportText("Some future server reason", languageCode: "zh-hans") == "Some future server reason")
        // Verify every key referenced by RGReportLocalization exists in en, zh-hans, and zh-hant
        for key in Set(RGReportLocalization.exactKeys.values) {
            for locale in ["en", "zh-hans", "zh-hant"] {
                let value = RGLocalizationManager.shared.localizedStringIfPresent(key, locale)
                assert(value != nil && !value!.isEmpty, "Missing report localization key \(key) in \(locale)")
            }
        }
        print("Localization checks passed: selected language, normalized regions, variadic formatting, literal percentages and report menus")
    }
}
