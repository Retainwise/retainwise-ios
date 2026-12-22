import Retainwise
import SwiftUI

/// A small app to try the SDK: two screens, a few buttons, and the survey events as they happen.
/// Put your publishable key and region host below (Settings · Install code in retainwise).
@main
struct RetainwiseDemoApp: App {
    static let key = "pk_test_REPLACE_ME"
    /// US https://api.retainwise.io · EU https://api.eu.retainwise.io · India https://api.in.retainwise.io.
    /// The local dev server works too from the simulator: http://127.0.0.1:8341
    static let apiHost = "https://api.retainwise.io"

    @StateObject private var events = EventFeed()

    init() {
        Retainwise.configure(key: Self.key, apiHost: Self.apiHost, options: RetainwiseOptions(debug: true))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(events)
                .onAppear { events.listen() }
        }
    }
}

/// Survey events, newest first.
final class EventFeed: ObservableObject {
    @Published var lines: [String] = []
    private var subscription: RetainwiseSubscription?

    func listen() {
        guard subscription == nil else { return }
        // Events arrive on the main thread.
        subscription = Retainwise.on { [weak self] event in self?.lines.insert(EventFeed.describe(event), at: 0) }
    }

    static func describe(_ e: RetainwiseEvent) -> String {
        switch e {
        case .shown(let s): return "shown \(s.prefix(8))"
        case .answered(_, let r): return "answer saved \(r.prefix(8))"
        case .completed(_, let r): return "completed \(r.prefix(8))"
        case .thanks: return "thank-you shown"
        case .closed(_, let done): return done ? "closed (finished)" : "closed (dismissed)"
        }
    }
}
