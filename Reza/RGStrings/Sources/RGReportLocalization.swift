import Foundation

// MARK: Regram — Telegram's server-driven report menus (`messages.report`, `stories.report`,
// `messages.reportSponsoredMessage`) and hardcoded ephemeral report options return English text for
// unofficial/community language packs such as zh-hans and zh-hant. Translate known English prompts
// and option labels locally without altering opaque server option payloads or non-English responses.

public enum RGReportLocalization {
    public static let exactKeys: [String: String] = [
        // Client-side title / comment / toast fallbacks (for incomplete community langpacks)
        "report user": "ReportContent.Title.User",
        "report bot": "ReportContent.Title.Bot",
        "report channel": "ReportContent.Title.Channel",
        "report group": "ReportContent.Title.Group",
        "report message": "ReportContent.Title.Message",
        "report story": "ReportContent.Title.Story",
        "report ad": "ReportContent.Title.Ad",
        "add comment": "ReportContent.Comment.Placeholder",
        "add comment (optional)": "ReportContent.Comment.PlaceholderOptional",
        "please help us by telling what is wrong with the message you have selected.": "ReportContent.Comment.Info",
        "send report": "ReportContent.Send",
        "telegram moderators will study your report. thank you!": "ReportContent.Succeed",

        // Root & generic prompts
        "report": "ReportContent.Prompt.Report",
        "what is wrong with this?": "ReportContent.Prompt.Generic",
        "what is wrong with this user?": "ReportContent.Prompt.User",
        "what is wrong with this message?": "ReportContent.Prompt.Message",
        "what is wrong with these messages?": "ReportContent.Prompt.Messages",
        "what is wrong with this channel?": "ReportContent.Prompt.Channel",
        "what is wrong with this group?": "ReportContent.Prompt.Group",
        "what is wrong with this chat?": "ReportContent.Prompt.Chat",
        "what is wrong with this bot?": "ReportContent.Prompt.Bot",
        "what is wrong with this story?": "ReportContent.Prompt.Story",
        "what is wrong with this photo?": "ReportContent.Prompt.Photo",
        "what is wrong with this video?": "ReportContent.Prompt.Video",
        "what is wrong with this profile?": "ReportContent.Prompt.Profile",
        "what is wrong with this ad?": "ReportContent.Prompt.Ad",
        "what is wrong with this content?": "ReportContent.Prompt.Content",
        "what is wrong with this post?": "ReportContent.Prompt.Post",
        "what is wrong with this comment?": "ReportContent.Prompt.Comment",
        "what is wrong with this sticker?": "ReportContent.Prompt.Sticker",
        "why are you reporting this?": "ReportContent.Prompt.WhyGeneric",
        "why are you reporting this user?": "ReportContent.Prompt.WhyUser",
        "why are you reporting this message?": "ReportContent.Prompt.WhyMessage",
        "why are you reporting these messages?": "ReportContent.Prompt.WhyMessages",
        "why are you reporting this channel?": "ReportContent.Prompt.WhyChannel",
        "why are you reporting this group?": "ReportContent.Prompt.WhyGroup",
        "why are you reporting this chat?": "ReportContent.Prompt.WhyChat",
        "why are you reporting this bot?": "ReportContent.Prompt.WhyBot",
        "why are you reporting this story?": "ReportContent.Prompt.WhyStory",
        "why are you reporting this ad?": "ReportContent.Prompt.WhyAd",
        "why don't you like this ad?": "ReportContent.Prompt.WhyAd",
        "choose a reason": "ReportContent.Prompt.ChooseReason",
        "choose a reason for reporting": "ReportContent.Prompt.ChooseReason",
        "select a reason": "ReportContent.Prompt.ChooseReason",
        "please choose a reason": "ReportContent.Prompt.ChooseReason",
        "please specify": "ReportContent.Prompt.Specify",
        "please specify the reason": "ReportContent.Prompt.Specify",
        "tell us more": "ReportContent.Prompt.MoreDetails",
        "more details": "ReportContent.Prompt.MoreDetails",
        "where is the violation?": "ReportContent.Prompt.WhereViolation",
        "what would you like to report?": "ReportContent.Prompt.WhatToReport",
        "what do you want to report?": "ReportContent.Prompt.WhatToReport",
        "choose what to report": "ReportContent.Prompt.WhatToReport",
        "select what to report": "ReportContent.Prompt.WhatToReport",
        "which part of the profile?": "ReportContent.Prompt.ProfilePart",

        // Category-specific submenu prompts
        "what kind of child abuse?": "ReportContent.Prompt.KindChildAbuse",
        "what kind of violence?": "ReportContent.Prompt.KindViolence",
        "what type of violence?": "ReportContent.Prompt.KindViolence",
        "what kind of illegal goods or services?": "ReportContent.Prompt.KindIllegalGoods",
        "what kind of illegal goods and services?": "ReportContent.Prompt.KindIllegalGoods",
        "what kind of illegal goods?": "ReportContent.Prompt.KindIllegalGoods",
        "what is being sold?": "ReportContent.Prompt.WhatIsBeingSold",
        "what kind of illegal adult content?": "ReportContent.Prompt.KindIllegalAdult",
        "what kind of adult content?": "ReportContent.Prompt.KindIllegalAdult",
        "what kind of personal data?": "ReportContent.Prompt.KindPersonalData",
        "what personal data is shared?": "ReportContent.Prompt.KindPersonalData",
        "what kind of scam or fraud?": "ReportContent.Prompt.KindScam",
        "what kind of scam?": "ReportContent.Prompt.KindScam",
        "what kind of fraud?": "ReportContent.Prompt.KindScam",
        "what kind of copyright infringement?": "ReportContent.Prompt.KindCopyright",
        "whose copyright is violated?": "ReportContent.Prompt.WhoseCopyright",
        "what kind of spam?": "ReportContent.Prompt.KindSpam",

        // Primary root options (matching Issue #69 and Telegram messages.report / ephemeral options)
        "i don't like it": "ReportContent.Option.IDontLikeIt",
        "child abuse": "ReportContent.Option.ChildAbuse",
        "violence": "ReportContent.Option.Violence",
        "illegal goods and services": "ReportContent.Option.IllegalGoodsAndServices",
        "illegal goods or services": "ReportContent.Option.IllegalGoodsAndServices",
        "illegal goods": "ReportContent.Option.IllegalGoods",
        "illegal adult content": "ReportContent.Option.IllegalAdultContent",
        "illegal sexual content": "ReportContent.Option.IllegalAdultContent",
        "personal data": "ReportContent.Option.PersonalData",
        "personal details": "ReportContent.Option.PersonalDetails",
        "scam or fraud": "ReportContent.Option.ScamOrFraud",
        "copyright": "ReportContent.Option.Copyright",
        "spam": "ReportContent.Option.Spam",
        "other": "ReportContent.Option.Other",
        "it's not illegal, but must be taken down": "ReportContent.Option.NotIllegalMustTakeDown",
        "not illegal, but must be taken down": "ReportContent.Option.NotIllegalMustTakeDown",
        "pornography": "ReportContent.Option.Pornography",
        "illegal drugs": "ReportContent.Option.IllegalDrugs",
        "fake account": "ReportContent.Option.FakeAccount",
        "fake": "ReportContent.Option.Fake",

        // Profile / target sub-options
        "profile photo": "ReportContent.Target.ProfilePhoto",
        "profile picture": "ReportContent.Target.ProfilePhoto",
        "avatar": "ReportContent.Target.ProfilePhoto",
        "profile video": "ReportContent.Target.ProfileVideo",
        "bio": "ReportContent.Target.Bio",
        "about": "ReportContent.Target.Bio",
        "description": "ReportContent.Target.Description",
        "name": "ReportContent.Target.Name",
        "username": "ReportContent.Target.Username",
        "name or username": "ReportContent.Target.NameOrUsername",
        "first or last name": "ReportContent.Target.Name",
        "message": "ReportContent.Target.Message",
        "messages": "ReportContent.Target.Messages",
        "chat messages": "ReportContent.Target.Messages",
        "messages in chat": "ReportContent.Target.Messages",
        "recent messages": "ReportContent.Target.RecentMessages",
        "story": "ReportContent.Target.Story",
        "stories": "ReportContent.Target.Stories",
        "channel": "ReportContent.Target.Channel",
        "personal channel": "ReportContent.Target.PersonalChannel",
        "emoji status": "ReportContent.Target.EmojiStatus",
        "status": "ReportContent.Target.Status",
        "entire account": "ReportContent.Target.EntireAccount",
        "whole account": "ReportContent.Target.EntireAccount",
        "the whole profile": "ReportContent.Target.EntireProfile",
        "profile": "ReportContent.Target.Profile",
        "account": "ReportContent.Target.Account",
        "title": "ReportContent.Target.Title",
        "group photo": "ReportContent.Target.GroupPhoto",
        "channel photo": "ReportContent.Target.ChannelPhoto",
        "group description": "ReportContent.Target.GroupDescription",
        "channel description": "ReportContent.Target.ChannelDescription",
        "posts": "ReportContent.Target.Posts",
        "comments": "ReportContent.Target.Comments",

        // Child abuse sub-options
        "child sexual abuse material": "ReportContent.ChildAbuse.CSAM",
        "child sexual abuse": "ReportContent.ChildAbuse.CSAM",
        "child pornography": "ReportContent.ChildAbuse.CSAM",
        "child exploitation": "ReportContent.ChildAbuse.Exploitation",
        "sexual exploitation of minors": "ReportContent.ChildAbuse.Exploitation",
        "child grooming": "ReportContent.ChildAbuse.Grooming",
        "grooming": "ReportContent.ChildAbuse.Grooming",
        "physical abuse": "ReportContent.ChildAbuse.PhysicalAbuse",
        "violence against children": "ReportContent.ChildAbuse.PhysicalAbuse",

        // Violence sub-options
        "terrorism": "ReportContent.Violence.Terrorism",
        "promoting terrorism": "ReportContent.Violence.PromotingTerrorism",
        "terrorism or extremism": "ReportContent.Violence.TerrorismOrExtremism",
        "calls for violence": "ReportContent.Violence.CallsForViolence",
        "calls to violence": "ReportContent.Violence.CallsForViolence",
        "incitement to violence": "ReportContent.Violence.CallsForViolence",
        "threats of violence": "ReportContent.Violence.Threats",
        "threats": "ReportContent.Violence.Threats",
        "graphic violence": "ReportContent.Violence.GraphicViolence",
        "extreme violence": "ReportContent.Violence.ExtremeViolence",
        "depicting violence": "ReportContent.Violence.GraphicViolence",
        "violent content": "ReportContent.Violence.ViolentContent",
        "organizing violence": "ReportContent.Violence.OrganizingViolence",
        "violent extremism": "ReportContent.Violence.Extremism",
        "animal abuse": "ReportContent.Violence.AnimalAbuse",
        "animal cruelty": "ReportContent.Violence.AnimalAbuse",
        "self-harm": "ReportContent.Violence.SelfHarm",
        "suicide or self-harm": "ReportContent.Violence.SuicideOrSelfHarm",
        "promoting suicide": "ReportContent.Violence.PromotingSuicide",
        "encouraging suicide": "ReportContent.Violence.PromotingSuicide",
        "suicide": "ReportContent.Violence.Suicide",
        "hate speech": "ReportContent.Violence.HateSpeech",
        "harassment": "ReportContent.Violence.Harassment",
        "harassment or bullying": "ReportContent.Violence.HarassmentOrBullying",
        "bullying": "ReportContent.Violence.Bullying",
        "human trafficking": "ReportContent.Violence.HumanTrafficking",
        "extortion": "ReportContent.Violence.Extortion",
        "blackmail": "ReportContent.Violence.Blackmail",

        // Illegal goods and services sub-options
        "weapons": "ReportContent.IllegalGoods.Weapons",
        "weapons or explosives": "ReportContent.IllegalGoods.WeaponsOrExplosives",
        "firearms": "ReportContent.IllegalGoods.Weapons",
        "illegal weapons": "ReportContent.IllegalGoods.Weapons",
        "drugs": "ReportContent.IllegalGoods.Drugs",
        "narcotics": "ReportContent.IllegalGoods.Drugs",
        "fake documents": "ReportContent.IllegalGoods.FakeDocuments",
        "forged documents": "ReportContent.IllegalGoods.FakeDocuments",
        "counterfeit documents": "ReportContent.IllegalGoods.FakeDocuments",
        "fake ids": "ReportContent.IllegalGoods.FakeDocuments",
        "counterfeit money": "ReportContent.IllegalGoods.CounterfeitMoney",
        "fake money": "ReportContent.IllegalGoods.CounterfeitMoney",
        "counterfeit currency": "ReportContent.IllegalGoods.CounterfeitMoney",
        "hacking": "ReportContent.IllegalGoods.Hacking",
        "hacking tools": "ReportContent.IllegalGoods.HackingTools",
        "hacking or malware": "ReportContent.IllegalGoods.HackingOrMalware",
        "malware": "ReportContent.IllegalGoods.Malware",
        "malware or viruses": "ReportContent.IllegalGoods.Malware",
        "cybercrime": "ReportContent.IllegalGoods.Cybercrime",
        "stolen data": "ReportContent.IllegalGoods.StolenData",
        "stolen credit cards": "ReportContent.IllegalGoods.StolenCards",
        "account selling": "ReportContent.IllegalGoods.AccountSelling",
        "selling accounts": "ReportContent.IllegalGoods.AccountSelling",
        "fake reviews": "ReportContent.IllegalGoods.FakeReviews",
        "fake followers": "ReportContent.IllegalGoods.FakeFollowers",
        "gambling": "ReportContent.IllegalGoods.Gambling",
        "illegal gambling": "ReportContent.IllegalGoods.IllegalGambling",
        "prostitution": "ReportContent.IllegalGoods.Prostitution",
        "escort services": "ReportContent.IllegalGoods.Prostitution",
        "illegal services": "ReportContent.IllegalGoods.IllegalServices",
        "other goods": "ReportContent.IllegalGoods.OtherGoods",
        "other illegal goods": "ReportContent.IllegalGoods.OtherIllegalGoods",
        "other goods or services": "ReportContent.IllegalGoods.OtherGoodsOrServices",
        "other illegal goods or services": "ReportContent.IllegalGoods.OtherGoodsOrServices",

        // Illegal adult content sub-options
        "non-consensual sexual content": "ReportContent.Adult.NonConsensual",
        "non-consensual pornography": "ReportContent.Adult.NonConsensual",
        "non-consensual intimate imagery": "ReportContent.Adult.NonConsensual",
        "non-consensual": "ReportContent.Adult.NonConsensual",
        "sharing intimate images without consent": "ReportContent.Adult.NonConsensual",
        "revenge porn": "ReportContent.Adult.RevengePorn",
        "bestiality": "ReportContent.Adult.Bestiality",
        "zoophilia": "ReportContent.Adult.Bestiality",
        "sexual violence": "ReportContent.Adult.SexualViolence",
        "adult content": "ReportContent.Adult.AdultContent",
        "explicit content": "ReportContent.Adult.ExplicitContent",
        "unsolicited adult content": "ReportContent.Adult.UnsolicitedAdult",
        "deepfakes": "ReportContent.Adult.Deepfakes",
        "sexual deepfakes": "ReportContent.Adult.SexualDeepfakes",
        "ai-generated sexual content": "ReportContent.Adult.SexualDeepfakes",

        // Personal data sub-options
        "private images": "ReportContent.PersonalData.PrivateImages",
        "private photos": "ReportContent.PersonalData.PrivatePhotos",
        "private photos or videos": "ReportContent.PersonalData.PrivateMedia",
        "intimate photos": "ReportContent.PersonalData.IntimatePhotos",
        "phone number": "ReportContent.PersonalData.PhoneNumber",
        "phone number or address": "ReportContent.PersonalData.PhoneOrAddress",
        "address": "ReportContent.PersonalData.Address",
        "home address": "ReportContent.PersonalData.HomeAddress",
        "contact details": "ReportContent.PersonalData.ContactDetails",
        "location": "ReportContent.PersonalData.Location",
        "passwords": "ReportContent.PersonalData.Passwords",
        "passwords or banking": "ReportContent.PersonalData.PasswordsOrBanking",
        "banking details": "ReportContent.PersonalData.BankingDetails",
        "financial data": "ReportContent.PersonalData.FinancialData",
        "credit card": "ReportContent.PersonalData.CreditCard",
        "login credentials": "ReportContent.PersonalData.LoginCredentials",
        "documents": "ReportContent.PersonalData.Documents",
        "id documents": "ReportContent.PersonalData.IDDocuments",
        "identity documents": "ReportContent.PersonalData.IDDocuments",
        "passport": "ReportContent.PersonalData.Passport",
        "doxxing": "ReportContent.PersonalData.Doxxing",
        "doxing": "ReportContent.PersonalData.Doxxing",
        "leaked data": "ReportContent.PersonalData.LeakedData",
        "data leak": "ReportContent.PersonalData.LeakedData",
        "database leak": "ReportContent.PersonalData.DatabaseLeak",
        "personal information": "ReportContent.PersonalData.PersonalInfo",

        // Scam or fraud sub-options
        "scam": "ReportContent.Scam.Scam",
        "fraud": "ReportContent.Scam.Fraud",
        "impersonation": "ReportContent.Scam.Impersonation",
        "impersonating me": "ReportContent.Scam.ImpersonatingMe",
        "impersonating someone else": "ReportContent.Scam.ImpersonatingOther",
        "impersonating a business": "ReportContent.Scam.ImpersonatingBusiness",
        "impersonating a public figure": "ReportContent.Scam.ImpersonatingPublicFigure",
        "impersonating telegram": "ReportContent.Scam.ImpersonatingTelegram",
        "fake official account": "ReportContent.Scam.FakeOfficialAccount",
        "phishing": "ReportContent.Scam.Phishing",
        "phishing link": "ReportContent.Scam.PhishingLink",
        "account theft": "ReportContent.Scam.AccountTheft",
        "stealing accounts": "ReportContent.Scam.AccountTheft",
        "financial fraud": "ReportContent.Scam.FinancialFraud",
        "investment scam": "ReportContent.Scam.InvestmentScam",
        "crypto scam": "ReportContent.Scam.CryptoScam",
        "cryptocurrency scam": "ReportContent.Scam.CryptoScam",
        "fake giveaway": "ReportContent.Scam.FakeGiveaway",
        "giveaway scam": "ReportContent.Scam.FakeGiveaway",
        "money scam": "ReportContent.Scam.FinancialFraud",
        "ponzi scheme": "ReportContent.Scam.PonziScheme",
        "pyramid scheme": "ReportContent.Scam.PyramidScheme",
        "fake goods or services": "ReportContent.Scam.FakeGoods",
        "fake shop": "ReportContent.Scam.FakeShop",
        "fake store": "ReportContent.Scam.FakeShop",
        "selling fake goods": "ReportContent.Scam.FakeGoods",
        "fraudulent services": "ReportContent.Scam.FraudulentServices",
        "job scam": "ReportContent.Scam.JobScam",
        "romance scam": "ReportContent.Scam.RomanceScam",
        "scam bot": "ReportContent.Scam.ScamBot",
        "fake bot": "ReportContent.Scam.FakeBot",
        "fake channel": "ReportContent.Scam.FakeChannel",
        "fake group": "ReportContent.Scam.FakeGroup",
        "misleading information": "ReportContent.Scam.MisleadingInfo",
        "false information": "ReportContent.Scam.FalseInfo",
        "misinformation": "ReportContent.Scam.Misinformation",
        "disinformation": "ReportContent.Scam.Disinformation",
        "fake news": "ReportContent.Scam.FakeNews",

        // Copyright sub-options
        "copyright infringement": "ReportContent.Copyright.Infringement",
        "my copyright": "ReportContent.Copyright.MyCopyright",
        "infringes my copyright": "ReportContent.Copyright.MyCopyright",
        "someone else's copyright": "ReportContent.Copyright.OtherCopyright",
        "third-party copyright": "ReportContent.Copyright.OtherCopyright",
        "pirated content": "ReportContent.Copyright.Piracy",
        "piracy": "ReportContent.Copyright.Piracy",
        "trademark": "ReportContent.Copyright.Trademark",
        "trademark infringement": "ReportContent.Copyright.Trademark",
        "counterfeit goods": "ReportContent.Copyright.CounterfeitGoods",

        // Spam sub-options
        "unwanted ads": "ReportContent.Spam.UnwantedAds",
        "advertising": "ReportContent.Spam.Advertising",
        "commercial spam": "ReportContent.Spam.CommercialSpam",
        "promotional spam": "ReportContent.Spam.CommercialSpam",
        "mass messaging": "ReportContent.Spam.MassMessaging",
        "bulk messaging": "ReportContent.Spam.MassMessaging",
        "flood": "ReportContent.Spam.Flood",
        "repetitive messages": "ReportContent.Spam.RepetitiveMessages",
        "bot spam": "ReportContent.Spam.BotSpam",
        "automated spam": "ReportContent.Spam.AutomatedSpam",
        "spam bot": "ReportContent.Spam.BotSpam",
        "scam or phishing": "ReportContent.Spam.ScamOrPhishing",
        "malicious links": "ReportContent.Spam.MaliciousLinks",
        "suspicious links": "ReportContent.Spam.SuspiciousLinks",
        "unwanted links": "ReportContent.Spam.UnwantedLinks",
        "unwanted invites": "ReportContent.Spam.UnwantedInvites",
        "added me to a group": "ReportContent.Spam.AddedToGroup",
        "unwanted messages": "ReportContent.Spam.UnwantedMessages",
        "this is spam": "ReportContent.Option.Spam",

        // Dislike / policy / sponsored ad report options
        "hide all ads": "ReportContent.Ad.HideAllAds",
        "remove ads": "ReportContent.Ad.RemoveAds",
        "hide ads": "ReportContent.Ad.HideAllAds",
        "don't show ads": "ReportContent.Ad.HideAllAds",
        "i'm not interested": "ReportContent.Ad.NotInterested",
        "not interested": "ReportContent.Ad.NotInterested",
        "irrelevant": "ReportContent.Ad.Irrelevant",
        "not relevant": "ReportContent.Ad.Irrelevant",
        "repetitive": "ReportContent.Ad.Repetitive",
        "already seen this": "ReportContent.Ad.AlreadySeen",
        "seen too often": "ReportContent.Ad.SeenTooOften",
        "misleading": "ReportContent.Ad.Misleading",
        "spam or misleading": "ReportContent.Ad.SpamOrMisleading",
        "misleading or scam": "ReportContent.Ad.MisleadingOrScam",
        "deceptive": "ReportContent.Ad.Deceptive",
        "clickbait": "ReportContent.Ad.Clickbait",
        "inappropriate": "ReportContent.Ad.Inappropriate",
        "inappropriate content": "ReportContent.Ad.InappropriateContent",
        "offensive": "ReportContent.Ad.Offensive",
        "offensive content": "ReportContent.Ad.OffensiveContent",
        "shocking content": "ReportContent.Ad.ShockingContent",
        "illegal": "ReportContent.Ad.Illegal",
        "illegal content": "ReportContent.Ad.IllegalContent",
        "prohibited content": "ReportContent.Ad.ProhibitedContent",
        "violates terms of service": "ReportContent.Policy.ViolatesToS",
        "violates ad guidelines": "ReportContent.Ad.ViolatesGuidelines",
        "violates telegram guidelines": "ReportContent.Policy.ViolatesGuidelines",
        "defamation": "ReportContent.Policy.Defamation",
        "insults": "ReportContent.Policy.Insults",
        "annoying": "ReportContent.Policy.Annoying",
        "disagree with it": "ReportContent.Policy.Disagree",
        "don't want to see this": "ReportContent.Policy.DontWantToSee"
    ]

    private static let subjectPromptKeys: [String: String] = [
        "user": "ReportContent.Prompt.User",
        "message": "ReportContent.Prompt.Message",
        "messages": "ReportContent.Prompt.Messages",
        "channel": "ReportContent.Prompt.Channel",
        "group": "ReportContent.Prompt.Group",
        "chat": "ReportContent.Prompt.Chat",
        "bot": "ReportContent.Prompt.Bot",
        "story": "ReportContent.Prompt.Story",
        "photo": "ReportContent.Prompt.Photo",
        "video": "ReportContent.Prompt.Video",
        "profile": "ReportContent.Prompt.Profile",
        "ad": "ReportContent.Prompt.Ad",
        "content": "ReportContent.Prompt.Content",
        "post": "ReportContent.Prompt.Post",
        "comment": "ReportContent.Prompt.Comment",
        "sticker": "ReportContent.Prompt.Sticker"
    ]

    public static func localize(_ text: String, languageCode: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return text
        }
        guard RGLocalizationManager.shared.canonicalLocale(languageCode) != RGFallbackLocale else {
            return text
        }

        let normalized = normalize(trimmed)
        if let key = lookupKey(for: normalized),
           let localized = RGLocalizationManager.shared.localizedStringIfPresent(key, languageCode) {
            return localized
        }
        return text
    }

    private static func normalize(_ text: String) -> String {
        let unifiedQuotes = text
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
        let collapsed = unifiedQuotes
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.lowercased()
    }

    private static func lookupKey(for normalized: String) -> String? {
        if let key = exactKeys[normalized] {
            return key
        }
        let stripped = normalized.trimmingCharacters(in: CharacterSet(charactersIn: "?.!:"))
        if stripped != normalized, let key = exactKeys[stripped] {
            return key
        }
        if let key = exactKeys[stripped + "?"] {
            return key
        }

        for prefix in ["what is wrong with this ", "what is wrong with these "] {
            if stripped.hasPrefix(prefix) {
                let subject = String(stripped.dropFirst(prefix.count))
                if let key = subjectPromptKeys[subject] {
                    return key
                }
            }
        }
        return nil
    }
}

public func rgLocalizedReportText(_ text: String, languageCode: String) -> String {
    return RGReportLocalization.localize(text, languageCode: languageCode)
}
