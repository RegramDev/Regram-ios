import Foundation

import RGAPIToken
import RGAPI
import RGConfig
import RGLogging

import AccountContext

import RGSimpleSettings
import TelegramCore

private func isRGBackendConfigured() -> Bool {
    guard !RG_CONFIG.botUsername.isEmpty,
          let baseURL = URL(string: RG_CONFIG.apiUrl),
          baseURL.host != nil,
          baseURL.scheme == "https" || baseURL.scheme == "http" else {
        return false
    }
    return true
}

public func updateRGWebSettingsInteractivelly(context: AccountContext) {
    guard isRGBackendConfigured() else {
        return
    }
    let _ = getRGApiToken(context: context).startStandalone(next: { token in
        let _ = getRGSettings(token: token).startStandalone(next: { webSettings in
            RGLogger.shared.log("RGAPI", "New RGWebSettings for id \(context.account.peerId.id._internalGetInt64Value()): \(webSettings) ")
            RGSimpleSettings.shared.canUseStealthMode = webSettings.global.storiesAvailable
            RGSimpleSettings.shared.canUseNY = webSettings.global.nyAvailable
            let _ = (context.account.postbox.transaction { transaction in
                updateAppConfiguration(transaction: transaction, { configuration -> AppConfiguration in
                    var configuration = configuration
                    configuration.rgWebSettings = webSettings
                    return configuration
                })
            }).startStandalone()
        }, error: { e in
            if case let .generic(errorMessage) = e, let errorMessage = errorMessage {
                RGLogger.shared.log("RGAPI", errorMessage)
            }
        })
    }, error: { e in
        if case let .generic(errorMessage) = e, let errorMessage = errorMessage {
            RGLogger.shared.log("RGAPI", errorMessage)
        }
    })
}


public func postRGWebSettingsInteractivelly(context: AccountContext, data: [String: Any]) {
    guard isRGBackendConfigured() else {
        return
    }
    let _ = getRGApiToken(context: context).startStandalone(next: { token in
        let _ = postRGSettings(token: token, data: data).startStandalone(error: { e in
            if case let .generic(errorMessage) = e, let errorMessage = errorMessage {
                RGLogger.shared.log("RGAPI", errorMessage)
            }
        })
    }, error: { e in
        if case let .generic(errorMessage) = e, let errorMessage = errorMessage {
            RGLogger.shared.log("RGAPI", errorMessage)
        }
    })
}
