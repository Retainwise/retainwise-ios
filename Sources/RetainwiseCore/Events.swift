import Foundation

/// What happened to a survey. The same events as the widget's `retainwise:*` DOM events.
public enum RetainwiseEvent: Equatable, Sendable {
    case shown(surveyId: String)
    /// An answer was saved (after each question).
    case answered(surveyId: String, responseId: String)
    /// The last answer was saved with `completed: true`.
    case completed(surveyId: String, responseId: String)
    /// The thank-you (or redirect) step is on screen.
    case thanks(surveyId: String)
    case closed(surveyId: String, completed: Bool)

    public enum Kind: String, Sendable, CaseIterable { case shown, answered, completed, thanks, closed }

    public var kind: Kind {
        switch self {
        case .shown: return .shown
        case .answered: return .answered
        case .completed: return .completed
        case .thanks: return .thanks
        case .closed: return .closed
        }
    }

    public var surveyId: String {
        switch self {
        case .shown(let s), .answered(let s, _), .completed(let s, _), .thanks(let s), .closed(let s, _): return s
        }
    }
}

/// Survey events, on the main thread. Every method is optional.
public protocol RetainwiseDelegate: AnyObject {
    func retainwiseDidShowSurvey(_ surveyId: String)
    func retainwiseDidSaveAnswer(surveyId: String, responseId: String)
    func retainwiseDidCompleteSurvey(surveyId: String, responseId: String)
    func retainwiseDidShowThanks(surveyId: String)
    func retainwiseDidCloseSurvey(surveyId: String, completed: Bool)
}

public extension RetainwiseDelegate {
    func retainwiseDidShowSurvey(_ surveyId: String) {}
    func retainwiseDidSaveAnswer(surveyId: String, responseId: String) {}
    func retainwiseDidCompleteSurvey(surveyId: String, responseId: String) {}
    func retainwiseDidShowThanks(surveyId: String) {}
    func retainwiseDidCloseSurvey(surveyId: String, completed: Bool) {}
}

/// Returned by `on(_:handler:)`; pass it to `off(_:)` to stop listening.
public struct RetainwiseSubscription: Hashable, Sendable {
    let id: UUID
}

/// Shows a survey on screen. The Retainwise (UI) target installs one for UIKit apps; tests install a fake.
/// Both methods are called on the main thread.
public protocol SurveyPresenting: AnyObject {
    /// Put the survey on screen. Return false when it can't be shown now (no window, something else is presented).
    func present(_ session: SurveySession) -> Bool
    /// Take it off screen. Safe to call when nothing is shown.
    func dismiss(_ session: SurveySession)
}
