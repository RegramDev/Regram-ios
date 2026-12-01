import Foundation

public protocol AllowedUserDefaultTypes {}

public protocol RGPreferenceCache {
    var preferenceKey: String { get }
    var preferenceStorage: UserDefaults { get }
    var isSharedPreference: Bool { get }
    func rebindSharedStorage(_ storage: UserDefaults)
    func invalidatePreferenceCache()
}

/* // This one is more painful than helpful
extension Bool: AllowedUserDefaultTypes {}
extension String: AllowedUserDefaultTypes {}
extension Int: AllowedUserDefaultTypes {}
extension Int32: AllowedUserDefaultTypes {}
extension Double: AllowedUserDefaultTypes {}
extension Float: AllowedUserDefaultTypes {}
extension Data: AllowedUserDefaultTypes {}
extension URL: AllowedUserDefaultTypes {}
//extension Dictionary<String, Any>: AllowedUserDefaultTypes {}
extension Array: AllowedUserDefaultTypes where Element: AllowedUserDefaultTypes {}
*/

// Does not support Optional types due to caching
@propertyWrapper
public class UserDefault<T>: RGPreferenceCache /*where T: AllowedUserDefaultTypes*/ {
    public let key: String
    private var _userDefaults: UserDefaults
    public var userDefaults: UserDefaults {
        self.cacheLock.lock()
        defer { self.cacheLock.unlock() }
        return self._userDefaults
    }
    private var cachedValue: T?
    private let cacheLock = NSRecursiveLock()
    public let isSharedPreference: Bool
    public var preferenceKey: String { self.key }
    public var preferenceStorage: UserDefaults { self.userDefaults }
    public func rebindSharedStorage(_ storage: UserDefaults) {
        self.cacheLock.lock()
        if self._userDefaults !== storage {
            self._userDefaults = storage
            self.cachedValue = nil
        }
        self.cacheLock.unlock()
    }
    public func invalidatePreferenceCache() { self.cacheLock.lock(); self.cachedValue = nil; self.cacheLock.unlock() }
    
    public init(key: String, userDefaults: UserDefaults = .standard, isShared: Bool = false) {
        self.key = key
        self._userDefaults = userDefaults
        self.isSharedPreference = isShared || (userDefaults !== UserDefaults.standard)
    }
    
    public var wrappedValue: T {
        get {
            self.cacheLock.lock()
            defer { self.cacheLock.unlock() }
            #if DEBUG && false
            RGtrace("UD.\(key)", what: "GET")
            #endif
            
            if let strongCachedValue = cachedValue {
                #if DEBUG && false
                RGtrace("UD", what: "CACHED \(key) \(strongCachedValue)")
                #endif
                return strongCachedValue
            }
            
            cachedValue = readFromUserDefaults()
            
            #if DEBUG
            RGtrace("UD.\(key)", what: "EXTRACTED: \(cachedValue!)")
            #endif
            return cachedValue!
        }
        set {
            self.cacheLock.lock()
            defer { self.cacheLock.unlock() }
            cachedValue = newValue
            #if DEBUG
            RGtrace("UD.\(key)", what: "CACHE UPDATED \(cachedValue!)")
            #endif
            _userDefaults.set(newValue, forKey: key)
        }
    }
    
    fileprivate func readFromUserDefaults() -> T {
        switch T.self {
        case is Bool.Type:
            return (_userDefaults.bool(forKey: key) as! T)
        case is String.Type:
            return (_userDefaults.string(forKey: key) as! T)
        case is Int64.Type:
            return (Int64(exactly: _userDefaults.integer(forKey: key)) as! T)
        case is Int32.Type:
            return (Int32(exactly: _userDefaults.integer(forKey: key)) as! T)
        case is Int.Type:
            return (_userDefaults.integer(forKey: key) as! T)
        case is Double.Type:
            return (_userDefaults.double(forKey: key) as! T)
        case is Float.Type:
            return (_userDefaults.float(forKey: key) as! T)
        case is Data.Type:
            return (_userDefaults.data(forKey: key) as! T)
        case is URL.Type:
            return (_userDefaults.url(forKey: key) as! T)
        case is Array<String>.Type:
            return (_userDefaults.stringArray(forKey: key) as! T)
        case is Array<Any>.Type:
            return (_userDefaults.array(forKey: key) as! T)
        default:
            fatalError("Unsupported UserDefault type \(T.self)")
            // cachedValue = (_userDefaults.object(forKey: key) as! T)
        }
    }
}

//public class AtomicUserDefault<T>: UserDefault<T> {
//    private let atomicCachedValue: AtomicWrapper<T?> = AtomicWrapper(value: nil)
//    
//    public override var wrappedValue: T {
//        get {
//            return atomicCachedValue.modify({ value in
//                if let strongValue = value {
//                    return strongValue
//                }
//                return self.readFromUserDefaults()
//            })!
//        }
//        set {
//            let _ = atomicCachedValue.modify({ _ in
//                userDefaults.set(newValue, forKey: key)
//                return newValue
//            })
//        }
//    }
//}



//  Based on ConcurrentDictionary.swift from https://github.com/peterprokop/SwiftConcurrentCollections

/// Thread-safe UserDefaults dictionary wrapper
/// - Important: Note that this is a `class`, i.e. reference (not value) type
/// - Important: Key can only be String type
public class UserDefaultsBackedDictionary<Key: Hashable, Value>: RGPreferenceCache {
    public let userDefaultsKey: String
    public let userDefaults: UserDefaults
        
    private var container: [Key: Value]? = nil
    private let rwlock = RWLock()
    private let threadSafe: Bool
    public var preferenceKey: String { self.userDefaultsKey }
    public var preferenceStorage: UserDefaults { self.userDefaults }
    public var isSharedPreference: Bool { self.userDefaults !== UserDefaults.standard }
    public func rebindSharedStorage(_ storage: UserDefaults) {}
    public func invalidatePreferenceCache() { self.rwlock.writeLock(); self.container = nil; self.rwlock.unlock() }

    private func readContainer<R>(_ body: ([Key: Value]) -> R) -> R {
        if threadSafe {
            rwlock.readLock()
            if let existing = container {
                let result = body(existing)
                rwlock.unlock()
                return result
            }
            rwlock.unlock()
            rwlock.writeLock()
            if container == nil {
                container = userDefaultsContainer
            }
            let result = body(container!)
            rwlock.unlock()
            return result
        }
        if container == nil {
            container = userDefaultsContainer
        }
        return body(container!)
    }

    public var keys: [Key] {
        return readContainer { Array($0.keys) }
    }

    public var values: [Value] {
        return readContainer { Array($0.values) }
    }
    
    public init(userDefaultsKey: String, userDefaults: UserDefaults = .standard, threadSafe: Bool) {
        self.userDefaultsKey = userDefaultsKey
        self.userDefaults = userDefaults
        // Settings are also consumed by background filtering and media workers.
        self.threadSafe = true
    }

    /// Sets the value for key
    ///
    /// - Parameters:
    ///   - value: The value to set for key
    ///   - key: The key to set value for
    public func set(value: Value, forKey key: Key) {
        if threadSafe {
            rwlock.writeLock()
        }
        _set(value: value, forKey: key)
        if threadSafe {
            rwlock.unlock()
        }
    }

    @discardableResult
    public func remove(_ key: Key) -> Value? {
        let result: Value?
        if threadSafe {
            rwlock.writeLock()
        }
        result = _remove(key)
        if threadSafe {
            rwlock.unlock()
        }
        return result
    }
    
    @discardableResult
    public func removeValue(forKey: Key) -> Value? {
        return self.remove(forKey)
    }

    public func contains(_ key: Key) -> Bool {
        return readContainer { $0.index(forKey: key) != nil }
    }

    public func value(forKey key: Key) -> Value? {
        return readContainer { $0[key] }
    }

    public func mutateValue(forKey key: Key, mutation: (Value) -> Value) {
        #if DEBUG
        RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "MUTATE")
        #endif
        if threadSafe {
            rwlock.writeLock()
        }
        if container == nil {
            container = userDefaultsContainer
            #if DEBUG
            RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "EXTRACTED: \(container!)")
            #endif
        } else {
            #if DEBUG
            RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "FROM CACHE: \(container!)")
            #endif
        }
        if let value = container![key] {
            container![key] = mutation(value)
            #if DEBUG
            RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "UPDATING CACHE \(key): \(value), \(container!)")
            #endif
            userDefaultsContainer = container!
            #if DEBUG
            RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "CACHE UPDATED \(key): \(value), \(container!)")
            #endif
        }
        if threadSafe {
            rwlock.unlock()
        }
    }
    
    public var isEmpty: Bool {
        return self.keys.isEmpty
    }

    // MARK: Subscript
    public subscript(key: Key) -> Value? {
        get {
            return value(forKey: key)
        }
        set {
            if threadSafe {
                rwlock.writeLock()
            }
            defer {
                if threadSafe {
                    rwlock.unlock()
                }
            }
            guard let newValue = newValue else {
                _remove(key)
                return
            }
            _set(value: newValue, forKey: key)
        }
    }

    // MARK: Private
    @inline(__always)
    private func _set(value: Value, forKey key: Key) {
        if container == nil {
            container = userDefaultsContainer
        }
        self.container![key] = value
        #if DEBUG
        RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "UPDATING CACHE \(key): \(value), \(container!)")
        #endif
        userDefaultsContainer = container!
        #if DEBUG
        RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "CACHE UPDATED \(key): \(value), \(container!)")
        #endif
    }

    @inline(__always)
    @discardableResult
    private func _remove(_ key: Key) -> Value? {
        if container == nil {
            container = userDefaultsContainer
        }
        guard let index = container!.index(forKey: key) else { return nil }

        let tuple = container!.remove(at: index)
        #if DEBUG
        RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "UPDATING CACHE REMOVE \(key) \(container!)")
        #endif
        userDefaultsContainer = container!
        #if DEBUG
        RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "CACHE UPDATED REMOVED \(key) \(container!)")
        #endif
        return tuple.value
    }
    
    private var userDefaultsContainer: [Key: Value] {
        get {
            return (userDefaults.dictionary(forKey: userDefaultsKey) as? [Key: Value]) ?? Dictionary<Key, Value>()
        }
        set {
            userDefaults.set(newValue, forKey: userDefaultsKey)
        }
    }
    
    public func drop() {
        #if DEBUG
        RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "DROPPING")
        #endif
        if threadSafe {
            rwlock.writeLock()
        }
        userDefaults.removeObject(forKey: userDefaultsKey)
        container = userDefaultsContainer
        #if DEBUG
        RGtrace("UD.\(userDefaultsKey)\(threadSafe ? "-ts" : "")", what: "DROPPED: \(container!)")
        #endif
        if threadSafe {
            rwlock.unlock()
        }
    }

}


#if DEBUG
private let queue = DispatchQueue(label: "app.reza.ios.trace", qos: .utility)

public func RGtrace(_ domain: String, what: @autoclosure() -> String) {
    let string = what()
    var rawTime = time_t()
    time(&rawTime)
    var timeinfo = tm()
    localtime_r(&rawTime, &timeinfo)
    
    var curTime = timeval()
    gettimeofday(&curTime, nil)
    let seconds = Int(curTime.tv_sec % 60)  // Extracting the current second
    let microseconds = curTime.tv_usec  // Full microsecond precision

    queue.async {
        let result = String(format: "[%@] %d-%d-%d %02d:%02d:%02d.%06d %@", arguments: [domain, Int(timeinfo.tm_year) + 1900, Int(timeinfo.tm_mon + 1), Int(timeinfo.tm_mday), Int(timeinfo.tm_hour), Int(timeinfo.tm_min), seconds, microseconds, string])
        
        print(result)
    }
}
#endif
