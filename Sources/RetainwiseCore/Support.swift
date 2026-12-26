import Foundation

/// SDK name and version, sent as `X-Retainwise-Client: ios/0.2.0`.
public enum RetainwiseSDK {
    public static let version = "0.2.0"
    public static let clientHeader = "ios/" + version
}

/// Settings for `configure`.
public struct RetainwiseOptions: Sendable {
    /// Log what the SDK does to the console (`[retainwise] …`).
    public var debug: Bool
    /// Override the language used to pick the survey's translation (default: the device's languages).
    public var locale: String?
    /// Give up on a request after this many seconds, so a slow API never holds up the queue. Default 10.
    public var timeout: TimeInterval
    /// Show surveys automatically when the server says one is due. Turn off to only use `show(survey:)`. Default on.
    public var autoShow: Bool

    public init(debug: Bool = false, locale: String? = nil, timeout: TimeInterval = 10, autoShow: Bool = true) {
        self.debug = debug
        self.locale = locale
        self.timeout = timeout
        self.autoShow = autoShow
    }
}

/// What the app tells the server about the device: `platform`, `app_version`, `os_version`, `device`.
public struct DeviceInfo: Sendable, Equatable {
    public var platform: String
    public var appVersion: String?
    public var osVersion: String
    /// phone | tablet | desktop
    public var device: String

    public init(platform: String = "ios", appVersion: String?, osVersion: String, device: String) {
        self.platform = platform
        self.appVersion = appVersion.map { String($0.prefix(32)) }
        self.osVersion = String(osVersion.prefix(32))
        self.device = device
    }

    /// The best guess without UIKit: the UI target replaces `device` with phone or tablet from UIDevice.
    public static var current: DeviceInfo {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let os = v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #if os(iOS)
        let device = "phone"
        #else
        let device = "desktop"
        #endif
        return DeviceInfo(appVersion: app, osVersion: os, device: device)
    }
}

/// Where ids and pending answers are kept. UserDefaults in apps; memory in tests.
public protocol RetainwiseStorage: AnyObject, Sendable {
    func string(_ key: String) -> String?
    func set(_ value: String?, for key: String)
}

/// A UserDefaults suite of its own (`com.retainwise.sdk`), so the app's own defaults are never touched.
public final class UserDefaultsStorage: RetainwiseStorage, @unchecked Sendable {
    private let defaults: UserDefaults

    public init(suiteName: String = "com.retainwise.sdk") {
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }

    public func string(_ key: String) -> String? { defaults.string(forKey: key) }

    public func set(_ value: String?, for key: String) {
        if let v = value { defaults.set(v, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}

public final class MemoryStorage: RetainwiseStorage, @unchecked Sendable {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    public init(_ initial: [String: String] = [:]) { values = initial }

    public func string(_ key: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[key] }

    public func set(_ value: String?, for key: String) { lock.lock(); values[key] = value; lock.unlock() }
}

enum Keys {
    static let anon = "retainwise_anon"
    static let user = "retainwise_user"
    static let userHash = "retainwise_user_hash"
    static let set = "retainwise_set"
    static let first = "retainwise_first"
    static let session = "retainwise_session"
    static let pending = "retainwise_pending"
    static let voice = "retainwise_voice"
}

enum Ids {
    /// uuid v4 in lower case (the server checks the version and variant digits).
    static func uuid() -> String { UUID().uuidString.lowercased() }

    /// `a_` + 32 lowercase hex.
    static func anonymous() -> String { "a_" + uuid().replacingOccurrences(of: "-", with: "") }

    static func isAnonymous(_ s: String?) -> Bool {
        guard let s = s else { return false }
        return s.range(of: "^a_[0-9a-f]{32}$", options: .regularExpression) != nil
    }
}

final class Logger: @unchecked Sendable {
    private let lock = NSLock()
    private var _debug = false
    var debug: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _debug }
        set { lock.lock(); _debug = newValue; lock.unlock() }
    }
    /// Tests capture lines here.
    var sink: (@Sendable (String) -> Void)?

    func log(_ items: Any...) {
        guard debug else { return }
        write(items.map { "\($0)" }.joined(separator: " "))
    }

    /// Always printed: problems the app's developer must fix (a wrong key, the wrong region).
    func warn(_ message: String) { write(message) }

    private func write(_ line: String) {
        let s = "[retainwise] " + line
        if let sink = sink { sink(s) } else { print(s) }
    }
}

/// A small lock helper.
final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ v: T) { value = v }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    @discardableResult
    func with<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&value) }
}
