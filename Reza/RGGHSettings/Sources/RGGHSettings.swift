import Foundation
import RGLogging
import RGGHSettingsScheme
import AccountContext
import TelegramCore


private final class RGGHSettingsFetchCoordinator {
    static let shared = RGGHSettingsFetchCoordinator()

    private let lock = NSLock()
    private var inFlightKeys: Set<String> = []
    private var nextAllowedUptimeByKey: [String: TimeInterval] = [:]

    private let successCooldown: TimeInterval = 6.0 * 60.0 * 60.0
    private let failureCooldown: TimeInterval = 15.0 * 60.0

    func beginIfNeeded(key: String) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.inFlightKeys.contains(key) {
            return false
        }
        if let nextAllowed = self.nextAllowedUptimeByKey[key], now < nextAllowed {
            return false
        }
        self.inFlightKeys.insert(key)
        return true
    }

    func finish(key: String, succeeded: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        self.lock.lock()
        self.inFlightKeys.remove(key)
        self.nextAllowedUptimeByKey[key] = now + (succeeded ? self.successCooldown : self.failureCooldown)
        self.lock.unlock()
    }
}


public func updateRGGHSettingsInteractivelly(context: AccountContext) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let locale = presentationData.strings.baseLanguageCode
    let buildNumber = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    let fetchKey = "\(buildNumber)|\(locale)"
    guard RGGHSettingsFetchCoordinator.shared.beginIfNeeded(key: fetchKey) else {
        return
    }
    let _ = Task {
        do {
            let settings = try await fetchRGGHSettings(locale: locale)
            RGGHSettingsFetchCoordinator.shared.finish(key: fetchKey, succeeded: true)
            let _ = await (context.account.postbox.transaction { transaction in
                guard currentAppConfiguration(transaction: transaction).rgGHSettings != settings else {
                    return
                }
                updateAppConfiguration(transaction: transaction, { configuration -> AppConfiguration in
                    var configuration = configuration
                    configuration.rgGHSettings = settings
                    return configuration
                })
            }).task()
        } catch {
            RGGHSettingsFetchCoordinator.shared.finish(key: fetchKey, succeeded: false)
            return
        }

    }
}


let maxRetries: Int = 3

enum RGGHFetchError: Error {
    case invalidURL
    case notFound
    case fetchFailed(statusCode: Int)
    case decodingFailed
}

func fetchRGGHSettings(locale: String) async throws -> RGGHSettings {
    let baseURL = "https://raw.githubusercontent.com/RegramDev/Regram-ios/master/Reza/RGGHSettings/Settings"
    var candidates: [String] = []
    if let buildNumber = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
        if locale != "en" {
            candidates.append("\(buildNumber)_\(locale).json")
        }
        candidates.append("\(buildNumber).json")
    }
    if locale != "en" {
        candidates.append("latest_\(locale).json")
    }
    candidates.append("latest.json")

    var lastError: Error?
    for candidate in candidates {
        let urlString = "\(baseURL)/\(candidate)"
        guard let url = URL(string: urlString) else {
            RGLogger.shared.log("RGGHSettings", "[0] Fetch failed for \(candidate). Invalid URL: \(urlString)")
            continue
        }

        attemptsOuter: for attempt in 1...maxRetries {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let httpResponse = response as? HTTPURLResponse else {
                    RGLogger.shared.log("RGGHSettings", "[\(attempt)] Fetch failed for \(candidate). Invalid response type: \(response)")
                    throw RGGHFetchError.fetchFailed(statusCode: -1)
                }

                switch httpResponse.statusCode {
                case 200:
                    do {
                        let jsonDecoder = JSONDecoder()
                        jsonDecoder.keyDecodingStrategy = .convertFromSnakeCase
                        let settings = try jsonDecoder.decode(RGGHSettings.self, from: data)
                        RGLogger.shared.log("RGGHSettings", "[\(attempt)] Fetched \(candidate): \(settings)")
                        return settings
                    } catch {
                        RGLogger.shared.log("RGGHSettings", "[\(attempt)] Failed to decode \(candidate): \(error)")
                        throw RGGHFetchError.decodingFailed
                    }
                case 404:
                    RGLogger.shared.log("RGGHSettings", "[\(attempt)] Not found \(candidate) on the remote.")
                    break attemptsOuter
                default:
                    RGLogger.shared.log("RGGHSettings", "[\(attempt)] Fetch failed for \(candidate), status code: \(httpResponse.statusCode)")
                    throw RGGHFetchError.fetchFailed(statusCode: httpResponse.statusCode)
                }
            } catch {
                lastError = error
                if attempt == maxRetries {
                    break
                }
                try await Task.sleep(nanoseconds: UInt64(attempt * 2 * 1_000_000_000))
            }
        }
    }

    RGLogger.shared.log("RGGHSettings", "All attempts failed. Last error: \(String(describing: lastError))")
    throw RGGHFetchError.fetchFailed(statusCode: -1)
}
