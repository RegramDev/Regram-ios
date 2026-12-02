import RGSimpleSettings
import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import AccountContext
import SwiftUI
import TelegramUIPreferences

// MARK: Regram — single source of truth for whether manual translation uses Apple System Translation.
public func rgShouldUseSystemManualTranslation(context: AccountContext) -> Bool {
    #if !targetEnvironment(macCatalyst)
    if #available(iOS 18.0, *) {
        if RGSimpleSettings.shared.translationBackendEnum == .system {
            return true
        }
        if RGSimpleSettings.shared.translationBackendIsExternal {
            return false
        }
        let translationConfiguration = TranslationConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
        if case .system = translationConfiguration.manual {
            return true
        }
    }
    #endif
    return false
}

public func presentTranslateScreen(
    context: AccountContext,
    text: String,
    entities: [MessageTextEntity] = [],
    canCopy: Bool,
    fromLanguage: String?,
    toLanguage: String? = nil,
    isExpanded: Bool = false,
    ignoredLanguages: [String]? = nil,
    replaceText: ((String, [MessageTextEntity]) -> Void)? = nil,
    translateChat: ((String, String) -> Void)? = nil,
    pushController: @escaping (ViewController) -> Void = { _ in },
    presentController: @escaping (ViewController) -> Void = { _ in },
    wasDismissed: (() -> Void)? = nil,
    display: (ViewController) -> Void
) {
    let useSystemTranslation = rgShouldUseSystemManualTranslation(context: context)
    
    if useSystemTranslation {
        presentSystemTranslateScreen(context: context, text: text, wasDismissed: wasDismissed)
    } else {
        wasDismissed?()
    }
}

private func presentSystemTranslateScreen(context: AccountContext, text: String, wasDismissed: (() -> Void)? = nil) {
    #if !targetEnvironment(macCatalyst)
    if #available(iOS 18.0, *), var presenter = context.sharedContext.mainWindow?.viewController?.view.window?.rootViewController {
        // MARK: Regram — selected text can come from a sheet presented over the chat.
        while let next = presenter.presentedViewController { presenter = next }
        var dismissImpl: (() -> Void)?
        let pickerView = TranslateScreenHostingView(text: text, completionHandler: { [weak presenter] in
            DispatchQueue.main.async(execute: {
                guard let presentedController = presenter?.presentedViewController, presentedController.isBeingDismissed == false else {
                    wasDismissed?()
                    return
                }
                dismissImpl?()
            })
        })
        let hostingController = UIHostingController(rootView: pickerView)
        hostingController.view.isHidden = true
        hostingController.modalPresentationStyle = .overCurrentContext
        presenter.present(hostingController, animated: true)
        dismissImpl = { [weak hostingController] in
            Queue.mainQueue().after(0.4, {
                hostingController?.dismiss(animated: false, completion: {
                    wasDismissed?()
                })
            })
        }
    } else {
        wasDismissed?()
    }
    #endif
}

#if !targetEnvironment(macCatalyst)
@available(iOS 18.0, *)
struct TranslateScreenHostingView: View {
    @State var presented = true
    var text: String
    var handler: () -> Void
    
    init(text: String, completionHandler: @escaping () -> Void) {
        self.text = text
        self.handler = completionHandler
    }
    
    var body: some View {
        Spacer()
            .translationPresentation(
                isPresented: $presented,
                text: text
            )
            .onChange(of: presented) { newValue in
                if newValue == false {
                    handler()
                }
            }
    }
}
#endif
