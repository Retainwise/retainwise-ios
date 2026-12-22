import Foundation
import SwiftUI
#if canImport(RetainwiseCore)
@_exported import RetainwiseCore
#endif

/// retainwise for iOS: in-app NPS and feedback surveys.
///
///     Retainwise.configure(key: "pk_live_…", apiHost: "https://api.retainwise.io")
///     Retainwise.identify(userId: user.id, traits: ["email": user.email, "first_name": user.firstName], userHash: hashFromYourServer)
///     Retainwise.screen("Settings")
///     Retainwise.track("report_exported")
///
/// Every call is safe from any thread, at any time (calls before `configure` are queued), and never throws.
public enum Retainwise {
    /// The engine behind these calls.
    public static var client: RetainwiseClient { RetainwiseClient.shared }

    public static var version: String { RetainwiseSDK.version }

    /// Start with your publishable key and your data region's host (both are in your install code):
    /// US `https://api.retainwise.io`, EU `https://api.eu.retainwise.io`, India `https://api.in.retainwise.io`.
    public static func configure(key: String, apiHost: String = RetainwiseClient.defaultHost, options: RetainwiseOptions = RetainwiseOptions()) {
        #if canImport(UIKit) && os(iOS)
        UIKitBridge.install(client)
        #endif
        client.configure(key: key, apiHost: apiHost, options: options)
    }

    /// The person using the app (call at log in). `userHash` = HMAC-SHA256 hex of `userId` with your identity secret,
    /// made on your server (never in the app). `email` and `name` traits are stored on the person; `first_name` and
    /// the rest fill personal text like `{{first_name | there}}` and can target surveys.
    public static func identify(userId: String?, traits: [String: RetainwiseValue] = [:], userHash: String? = nil) {
        client.identify(userId: userId, traits: traits, userHash: userHash)
    }

    /// Something the person did; may show a survey waiting for this event.
    public static func track(_ name: String, properties: [String: RetainwiseValue] = [:]) {
        client.track(name, properties: properties)
    }

    /// The screen the person is on. Surveys can target screens; each call checks for a survey.
    public static func screen(_ name: String) { client.screen(name) }

    /// Put the person in a company (account).
    public static func group(id: String, traits: [String: RetainwiseValue] = [:]) { client.group(id: id, traits: traits) }

    /// The person's language and country, when the app knows better than the device. nil leaves a value unchanged;
    /// an empty string clears it.
    public static func set(language: String? = nil, country: String? = nil) { client.set(language: language, country: country) }

    /// Open a survey by its key (or id) from code. `force` skips every rule (test key or development only).
    public static func show(survey: String, force: Bool = false) { client.show(survey: survey, force: force) }

    /// Close the survey on screen (not counted as dismissed by the person).
    public static func close() { client.close() }

    /// Log out: forgets the user and starts a new anonymous id.
    public static func reset() { client.reset() }

    /// Show a survey payload (the `survey` object from the API) without saving anything: for design checks.
    public static func preview(_ survey: Survey, traits: [String: RetainwiseValue]? = nil) {
        #if canImport(UIKit) && os(iOS)
        UIKitBridge.install(client)
        #endif
        client.preview(survey, traits: traits)
    }

    /// Survey events on the main thread. Held weakly.
    public static var delegate: RetainwiseDelegate? {
        get { client.delegate }
        set { client.delegate = newValue }
    }

    /// Closure events on the main thread. `nil` kind = every event.
    @discardableResult
    public static func on(_ kind: RetainwiseEvent.Kind? = nil, _ handler: @escaping (RetainwiseEvent) -> Void) -> RetainwiseSubscription {
        client.on(kind, handler)
    }

    public static func off(_ subscription: RetainwiseSubscription) { client.off(subscription) }

    /// Send answers kept while offline now (also done at launch, on foreground and when the network is back).
    public static func flush() { client.flush() }
}

public extension View {
    /// Tells retainwise this screen is showing (`Retainwise.screen(name)` on appear).
    ///
    ///     SettingsView().retainwiseScreen("Settings")
    func retainwiseScreen(_ name: String) -> some View {
        onAppear { Retainwise.screen(name) }
    }
}
