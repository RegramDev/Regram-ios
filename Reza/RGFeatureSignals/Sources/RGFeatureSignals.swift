// MARK: Regram
import Foundation
import RGSimpleSettings
import SwiftSignalKit

public func rgFeatureBoolSignal(_ rawKey: String, defaultValue: Bool) -> Signal<Bool, NoError> {
    let key = RGFeaturePreferences.key(rawKey)
    func current() -> Bool { RGFeaturePreferences.bool(key, default: defaultValue) }
    return Signal<Bool, NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: RGFeaturePreferences.didChange, object: nil, queue: nil) { notification in
            if let changedKey = notification.userInfo?[RGFeaturePreferences.changedKeyUserInfoKey] as? String, changedKey != key {
                return
            }
            subscriber.putNext(current())
        }
        subscriber.putNext(current())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    } |> distinctUntilChanged
}
public func rgFeatureStringSignal(_ rawKey: String, defaultValue: String) -> Signal<String, NoError> {
    let key = RGFeaturePreferences.key(rawKey)
    func current() -> String { RGFeaturePreferences.string(key, default: defaultValue) }
    return Signal<String, NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: RGFeaturePreferences.didChange, object: nil, queue: nil) { notification in
            if let changedKey = notification.userInfo?[RGFeaturePreferences.changedKeyUserInfoKey] as? String, changedKey != key {
                return
            }
            subscriber.putNext(current())
        }
        subscriber.putNext(current())
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    } |> distinctUntilChanged
}

public func rgFeatureBottomBarSettingsSignal() -> Signal<RGBottomBarSettings, NoError> {
    return Signal<RGBottomBarSettings, NoError> { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: RGTabBarLayoutPolicy.settingsChanged, object: nil, queue: nil) { _ in
            subscriber.putNext(RGSimpleSettings.shared.bottomBarSettings)
        }
        subscriber.putNext(RGSimpleSettings.shared.bottomBarSettings)
        return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
    } |> distinctUntilChanged
}
