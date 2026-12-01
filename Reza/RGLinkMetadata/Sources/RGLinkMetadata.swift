// MARK: Regram — preview rules from the Nagram reference and its public metadata feed.
import RGSimpleSettings
import Foundation
import SwiftSignalKit
import TelegramCore

public struct RGPagePreviewRule: Codable, Equatable {
    public let regex: String
    public let replace: String
}

public struct RGPagePreviewDomain: Codable, Equatable {
    public let domain: String
    public let rules: [RGPagePreviewRule]
    public let regex: Bool?
}

public struct RGInlineBotRule: Codable, Equatable {
    public let username: String
    public let rules: [String]
}

private struct PagePreviewPayload: Codable {
    let domains: [RGPagePreviewDomain]
}

private struct InlineBotPayload: Codable {
    let data: [RGInlineBotRule]
}

/// Shared loader for the Android-compatible metadata published in
/// `@nagram_remote_metadata`. Cached rules remain usable offline.
public final class RGLinkMetadata {
    public static let shared = RGLinkMetadata()

    private static let channelName = "nagram_remote_metadata"
    private static let cacheKey = "rg.linkMetadata.cache.v1"
    private static let updateKey = "rg.linkMetadata.updatedAt.v1"
    private static let ttl: TimeInterval = 15.0 * 60.0

    private struct CompiledPageDomain {
        let domainLowercased: String
        let preservesQueryOrFragment: Bool
        let rules: [(regex: NSRegularExpression, replace: String)]
    }

    private struct CompiledInlineBotRule {
        let rule: RGInlineBotRule
        let regexes: [NSRegularExpression]
    }

    private let lock = NSLock()
    private var pagePreviewDomains: [RGPagePreviewDomain]
    private var compiledPageDomains: [String: CompiledPageDomain]
    private var inlineRules: [RGInlineBotRule]
    private var compiledInlineRules: [CompiledInlineBotRule]
    private var refreshDisposable: MetaDisposable?

    private init() {
        let cached = Self.decodeMessages(UserDefaults.standard.stringArray(forKey: Self.cacheKey) ?? [])
        let pages = Self.mergedWithDefaults(cached.pages)
        let inline = cached.inline.isEmpty ? Self.defaultInlineBotRules : cached.inline
        self.pagePreviewDomains = pages
        self.compiledPageDomains = Self.compilePageDomains(pages)
        self.inlineRules = inline
        self.compiledInlineRules = Self.compileInlineRules(inline)
    }

    private static func compilePageDomains(_ domains: [RGPagePreviewDomain]) -> [String: CompiledPageDomain] {
        var map: [String: CompiledPageDomain] = [:]
        for item in domains {
            let key = item.domain.lowercased()
            if map[key] != nil { continue }
            var compiled: [(NSRegularExpression, String)] = []
            var needsQueryOrFragment = false
            for rule in item.rules {
                guard let expression = try? NSRegularExpression(pattern: rule.regex) else { continue }
                if rule.regex.contains("?") || rule.regex.contains("#") {
                    needsQueryOrFragment = true
                }
                compiled.append((expression, rule.replace))
            }
            if !compiled.isEmpty {
                map[key] = CompiledPageDomain(domainLowercased: key, preservesQueryOrFragment: needsQueryOrFragment, rules: compiled)
            }
        }
        return map
    }

    private static func compileInlineRules(_ rules: [RGInlineBotRule]) -> [CompiledInlineBotRule] {
        return rules.compactMap { item in
            let regexes = item.rules.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
            return regexes.isEmpty ? nil : CompiledInlineBotRule(rule: item, regexes: regexes)
        }
    }

    public func previewUrl(_ value: String) -> String {
        let settings = RGSimpleSettings.shared
        guard settings.fixLinkPreviews else { return value }
        // Explicitly customized X/Instagram hosts take precedence over the reference/feed rules.
        let customHost = settings.linkPreviewXHost != RGLinkPreviewRules.defaultXHost || settings.linkPreviewInstagramHost != RGLinkPreviewRules.defaultInstagramHost
        if customHost {
            let qualified = value.contains("://") ? value : "https://" + value
            let host = URLComponents(string: qualified)?.host?.lowercased() ?? ""
            let hasOverride = (["x.com", "www.x.com", "twitter.com", "www.twitter.com"].contains(host) && settings.linkPreviewXHost != RGLinkPreviewRules.defaultXHost)
                || (["instagram.com", "www.instagram.com"].contains(host) && settings.linkPreviewInstagramHost != RGLinkPreviewRules.defaultInstagramHost)
            if hasOverride { return RGLinkPreviewRules.repair(value) }
        }
        let parsedValue = value.range(of: "://") == nil ? "https://\(value)" : value
        guard var components = URLComponents(string: parsedValue),
              let scheme = components.scheme?.lowercased(), (scheme == "https" || scheme == "http"),
              let host = components.host?.lowercased() else {
            return value
        }
        if scheme == "http" {
            components.scheme = "https"
        }
        self.lock.lock()
        let domain = self.compiledPageDomains[host]
        self.lock.unlock()
        guard let domain else {
            return RGLinkPreviewRules.repair(value)
        }
        if !domain.preservesQueryOrFragment {
            components.query = nil
            components.fragment = nil
        }
        guard let sanitizedValue = components.string else {
            return value
        }
        var result = sanitizedValue
        for rule in domain.rules {
            result = rule.regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: rule.replace)
        }
        guard result != sanitizedValue, let resultComponents = URLComponents(string: result), resultComponents.scheme?.lowercased() == "https", resultComponents.host != nil, resultComponents.user == nil, resultComponents.password == nil else {
            return value
        }
        return result
    }

    public func currentInlineBotRules() -> [RGInlineBotRule] {
        self.lock.lock()
        let result = self.inlineRules
        self.lock.unlock()
        return result
    }

    public func inlineBot(for text: String) -> RGInlineBotRule? {
        self.lock.lock()
        let compiled = self.compiledInlineRules
        self.lock.unlock()
        let range = NSRange(text.startIndex..., in: text)
        for item in compiled {
            for expression in item.regexes {
                if expression.firstMatch(in: text, range: range) != nil {
                    return item.rule
                }
            }
        }
        return nil
    }

    public func refreshIfNeeded(engine: TelegramEngine) {
        let updatedAt = UserDefaults.standard.double(forKey: Self.updateKey)
        guard Date().timeIntervalSince1970 - updatedAt >= Self.ttl else { return }
        self.lock.lock()
        guard self.refreshDisposable == nil else {
            self.lock.unlock()
            return
        }
        let holder = MetaDisposable()
        self.refreshDisposable = holder
        self.lock.unlock()

        let signal = engine.peers.resolvePeerByName(name: Self.channelName, referrer: nil, ageLimit: 60)
        |> mapToSignal { result -> Signal<EnginePeer.Id?, NoError> in
            guard case let .result(peer) = result else { return .complete() }
            return .single(peer?.id)
        }
        |> mapToSignal { peerId -> Signal<[String], NoError> in
            guard let peerId else { return .single([]) }
            return engine.messages.searchMessages(location: .peer(peerId: peerId, fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "#", state: nil, limit: 20)
            |> map { result, _ in result.messages.map(\.text) }
        }
        holder.set(signal.start(next: { [weak self] messages in
            guard let self, !messages.isEmpty else { return }
            let decoded = Self.decodeMessages(messages)
            guard !decoded.pages.isEmpty || !decoded.inline.isEmpty else { return }
            self.lock.lock()
            if !decoded.pages.isEmpty {
                let merged = Self.mergedWithDefaults(decoded.pages)
                self.pagePreviewDomains = merged
                self.compiledPageDomains = Self.compilePageDomains(merged)
            }
            if !decoded.inline.isEmpty {
                self.inlineRules = decoded.inline
                self.compiledInlineRules = Self.compileInlineRules(decoded.inline)
            }
            self.lock.unlock()
            UserDefaults.standard.set(messages, forKey: Self.cacheKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.updateKey)
            DispatchQueue.main.async { NotificationCenter.default.post(name: RGLinkPreviewRules.didChangeNotification, object: nil) }
        }, completed: { [weak self] in
            self?.lock.lock()
            if self?.refreshDisposable === holder { self?.refreshDisposable = nil }
            self?.lock.unlock()
            holder.dispose()
        }))
    }

    /// MARK: Regram — the feed overrides built-in domains it names; domains it omits (including any
    /// whose rules were dropped as invalid) keep the built-in rule instead of losing repair entirely.
    private static func mergedWithDefaults(_ pages: [RGPagePreviewDomain]) -> [RGPagePreviewDomain] {
        let named = Set(pages.map { $0.domain.lowercased() })
        return pages + Self.defaultPagePreviewDomains.filter { !named.contains($0.domain.lowercased()) }
    }

    private static func decodeMessages(_ messages: [String]) -> (pages: [RGPagePreviewDomain], inline: [RGInlineBotRule]) {
        var pages: [RGPagePreviewDomain] = []
        var inline: [RGInlineBotRule] = []
        let decoder = JSONDecoder()
        for message in messages {
            if message.hasPrefix("#pagepreview"), let data = String(message.dropFirst("#pagepreview".count)).data(using: .utf8), let payload = try? decoder.decode(PagePreviewPayload.self, from: data) {
                pages.append(contentsOf: payload.domains.filter(Self.isValidPagePreviewDomain))
            } else if message.hasPrefix("#inlinebot"), let data = String(message.dropFirst("#inlinebot".count)).data(using: .utf8), let payload = try? decoder.decode(InlineBotPayload.self, from: data) {
                inline.append(contentsOf: payload.data.filter(Self.isValidInlineBotRule))
            }
        }
        return (pages, inline)
    }

    private static func isValidInlineBotRule(_ item: RGInlineBotRule) -> Bool {
        let username = item.username
        guard username.count >= 4, username.count <= 32,
              username.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "_" }),
              !item.rules.isEmpty, item.rules.count <= 32 else {
            return false
        }
        return item.rules.allSatisfy { pattern in
            guard !pattern.isEmpty, pattern.count <= 512 else { return false }
            return (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])) != nil
        }
    }

    private static func isValidPagePreviewDomain(_ item: RGPagePreviewDomain) -> Bool {
        guard item.regex != true, !item.domain.isEmpty, item.domain.count <= 253, !item.rules.isEmpty, item.rules.count <= 8,
              let components = URLComponents(string: "https://\(item.domain)"), components.host?.lowercased() == item.domain.lowercased(), components.path.isEmpty else {
            return false
        }
        return item.rules.allSatisfy { rule in
            // MARK: Regram — a feed still pointing at a dead fixer falls back to the built-in host.
            if RGLinkPreviewRules.retiredInstagramHosts.contains(where: { rule.replace.lowercased().contains($0) }) {
                return false
            }
            guard !rule.regex.isEmpty, rule.regex.count <= 512, rule.replace.count <= 512, !rule.replace.contains("\n"), !rule.replace.contains("\r") else {
                return false
            }
            return (try? NSRegularExpression(pattern: rule.regex)) != nil
        }
    }

    private static let defaultPagePreviewDomains: [RGPagePreviewDomain] = [
        .init(domain: "x.com", rules: [.init(regex: "x\\.com", replace: "fixupx.com")], regex: false),
        .init(domain: "twitter.com", rules: [.init(regex: "twitter\\.com", replace: "fxtwitter.com")], regex: false),
        .init(domain: "coolapk.com", rules: [.init(regex: "coolapk\\.com", replace: "coolapk1s.com")], regex: false),
        .init(domain: "www.coolapk.com", rules: [.init(regex: "coolapk\\.com", replace: "coolapk1s.com")], regex: false),
        .init(domain: "www.instagram.com", rules: [.init(regex: "www\\.instagram\\.com", replace: RGLinkPreviewRules.defaultInstagramHost)], regex: false),
        .init(domain: "instagram.com", rules: [.init(regex: "instagram\\.com", replace: RGLinkPreviewRules.defaultInstagramHost)], regex: false),
        .init(domain: "vm.tiktok.com", rules: [.init(regex: "vm\\.tiktok\\.com", replace: "vm.vxtiktok.com")], regex: false),
        .init(domain: "www.tiktok.com", rules: [.init(regex: "www\\.tiktok\\.com", replace: "www.vxtiktok.com")], regex: false),
        .init(domain: "www.reddit.com", rules: [.init(regex: "www\\.reddit\\.com", replace: "www.vxreddit.com")], regex: false),
        .init(domain: "reddit.com", rules: [.init(regex: "reddit\\.com", replace: "vxreddit.com")], regex: false),
        .init(domain: "bsky.app", rules: [.init(regex: "bsky\\.app", replace: "fxbsky.app")], regex: false),
        .init(domain: "www.pixiv.net", rules: [.init(regex: "www\\.pixiv\\.net", replace: "www.phixiv.net")], regex: false),
        .init(domain: "www.miyoushe.com", rules: [.init(regex: "www\\.miyoushe\\.com", replace: "www.miyoushe.pp.ua")], regex: false),
        .init(domain: "m.miyoushe.com", rules: [.init(regex: "m\\.miyoushe\\.com", replace: "www.miyoushe.pp.ua"), .init(regex: "(/#)|(\\?.*?/#)", replace: "")], regex: false),
        .init(domain: "www.hoyolab.com", rules: [.init(regex: "www\\.hoyolab\\.com", replace: "www.hoyolab.pp.ua")], regex: false),
        .init(domain: "m.moec.top", rules: [.init(regex: "m\\.moec\\.top/notes", replace: "t.me/iv?rhash=06c9960651c612&url=https://m.moec.top/notes")], regex: false),
        .init(domain: "sir.social", rules: [.init(regex: "sir\\.social", replace: "t.me/iv?rhash=f71a01ee06ddcd&url=https://sir.social")], regex: false),
    ]

    private static let defaultInlineBotRules: [RGInlineBotRule] = [
        .init(username: "twitter_loli_bot", rules: ["https?://(?:www\\.)?twitter\\.com/(\\w+/status/\\d+)", "https?://(?:www\\.)?x\\.com/(\\w+/status/\\d+)"]),
        .init(username: "Pixiv_bot", rules: ["https?://www\\.pixiv\\.net(?:/\\w+)?/artworks/\\S+"]),
        .init(username: "Music163bot", rules: ["https?://music\\.163\\.com/song\\?id=(\\d+)"]),
        .init(username: "autoivbot", rules: [
            "https?://www\\.ithome\\.com/\\S+", "https?://(?:.*?\\.)?v2ex\\.com/t/\\S+", "https?://www\\.nodeseek\\.com/\\S+", "https?://linux\\.do/t/topic/\\S+", "(?!\\S+\\.git)https?://github\\.com/[\\w-]+/[\\w.\\-]+(?:\\?\\S+)?$", "https?://(?:www\\.)?instagram\\.com/(p|reel)/([\\w-]+)/?", "https?://bsky\\.app/(profile/\\S+/post/\\S+)", "https?://(www\\.hoyolab|www\\.miyoushe)\\.com((?:/\\w+)?/article/\\d+)", "https?://m\\.(hoyolab|miyoushe)\\.com(/\\w+)?(?:\\?)?.*#(.*)"
        ]),
    ]
}
