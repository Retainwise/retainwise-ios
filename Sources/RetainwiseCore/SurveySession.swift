import Foundation

/// One survey on screen: its answers, logic, the response id saved after every question, the display and dismiss
/// calls. The UI asks it what to show and tells it what was answered. Thread-safe.
public final class SurveySession: @unchecked Sendable {
    public enum Step: Equatable, Sendable {
        /// Ask question `index`.
        case question(Int)
        /// Show the thank-you or redirect step `index`; it closes by itself.
        case ending(Int)
        /// Nothing left: the survey closes.
        case close
    }

    public let survey: Survey
    public let flow: SurveyFlow
    /// Built-in strings in the survey's language, with the survey's own wording on top.
    public let strings: [String: String]
    /// The client-made response id, the same for every save of this survey (uuid v4).
    public let responseId: String
    public let displayId: String
    /// Where pictures (logo, message images) are served: `<apiHost>/media/`.
    public let mediaBaseURL: String
    /// A preview saves nothing.
    public let isPreview: Bool

    private let traits: [String: RetainwiseValue]
    private weak var client: RetainwiseClient?
    private struct State {
        var answers: [String: RetainwiseValue] = [:]
        var done = false
        var closed = false
        var started = false
    }
    private let state = Locked(State())

    init(survey: Survey, client: RetainwiseClient?, traits: [String: RetainwiseValue], mediaBaseURL: String, preview: Bool) {
        self.survey = survey
        self.flow = SurveyFlow(questions: survey.questions)
        self.strings = Strings.resolve(locale: survey.locale, overrides: survey.ui)
        self.responseId = Ids.uuid()
        self.displayId = Ids.uuid()
        self.traits = traits
        self.client = client
        self.mediaBaseURL = mediaBaseURL
        self.isPreview = preview
    }

    /// A session that saves nothing, for SwiftUI previews and design checks.
    public static func preview(_ survey: Survey, traits: [String: RetainwiseValue] = [:], mediaBaseURL: String = "https://api.retainwise.io/media/") -> SurveySession {
        SurveySession(survey: survey, client: nil, traits: traits, mediaBaseURL: mediaBaseURL, preview: true)
    }

    public var answers: [String: RetainwiseValue] { state.get().answers }
    /// True once the last answer was given (the response is complete).
    public var isDone: Bool { state.get().done }
    public var isClosed: Bool { state.get().closed }

    /// `{{first_name | there}}` filled from the person's traits.
    public func personal(_ s: String) -> String { PersonalText.fill(s, traits: traits) }

    /// A built-in string (`next`, `submit`, `vRecord`, …).
    public func t(_ key: String) -> String { strings[key] ?? key }

    /// The first step to show, or nil when nothing applies (the survey then closes without a display).
    public func firstStep() -> Step {
        guard let i = flow.from(0, answers) else { return .close }
        return survey.questions[i].type.isEnding ? .ending(i) : .question(i)
    }

    /// Records the display (once). Called by the client after the survey is on screen.
    func start() {
        let first = state.with { s -> Bool in
            if s.started { return false }
            s.started = true
            return true
        }
        guard first, !isPreview, let client = client else { return }
        client.send("displays", ["id": .string(displayId), "survey_id": .string(survey.id), "version": .int(survey.version)])
    }

    /// "2 of 5", or nil for one-question surveys and endings.
    public func progress(_ i: Int) -> String? {
        let total = flow.stepCount
        guard total > 1, i >= 0, i < survey.questions.count, !survey.questions[i].type.isEnding else { return nil }
        return "\(flow.stepNumber(i)) \(t("of")) \(total)"
    }

    /// True when answering step `i` ends the survey (the button says Submit).
    public func isLast(_ i: Int) -> Bool { flow.isLast(i, answers) }

    /// May question `i` be answered with a voice note? No when the survey doesn't ask for one, or the server has said
    /// it takes no recordings: people type instead.
    public func takesVoice(_ i: Int) -> Bool {
        i >= 0 && i < survey.questions.count && survey.questions[i].voice && client?.voice.takesVoice != false
    }

    /// Answer step `i` (nil, "" or [] = skipped) and save the whole answer set. Returns what comes next.
    /// `voice`: the recording of a voice note, when `value` has its label (`Strings.voiceAnswer`). It is sent once the
    /// answer is saved, never before, and deleted from the phone afterwards. A preview sends nothing and deletes it.
    @discardableResult
    public func answer(_ i: Int, _ value: RetainwiseValue?, voice: VoiceClip? = nil) -> Step {
        guard i >= 0, i < survey.questions.count else {
            if let v = voice { try? FileManager.default.removeItem(at: v.file) }
            return .close
        }
        let q = survey.questions[i]
        if let v = voice {
            if !isPreview, let c = client {
                c.keep(v, response: responseId, question: q.id) // before the save, whose reply says how to send it
            } else {
                try? FileManager.default.removeItem(at: v.file)
            }
        }
        let (next, last, snapshot): (Int?, Bool, [String: RetainwiseValue]) = state.with { s in
            if SurveySession.isEmpty(value) { s.answers[q.id] = nil } else { s.answers[q.id] = value }
            let n = flow.next(i, s.answers)
            let last = n == nil || survey.questions[n!].type.isEnding
            if last { s.done = true }
            return (n, last, s.answers)
        }
        save(snapshot, completed: last)
        guard let n = next else {
            client?.end(self, finished: true, dismissUI: true)
            return .close
        }
        return survey.questions[n].type.isEnding ? .ending(n) : .question(n)
    }

    /// The UI shows an ending: emits `thanks`. The UI closes it after `endingDelay(i)` seconds.
    public func showedEnding(_ i: Int) {
        client?.emit(.thanks(surveyId: survey.id))
    }

    /// How long an ending stays: 1.2 s before a redirect opens, 4 s for a thank-you.
    public func endingDelay(_ i: Int) -> TimeInterval {
        survey.questions[i].type == .redirect ? 1.2 : 4
    }

    /// The person closed it (close button, swipe down): `finished: false` records a dismiss unless all was answered.
    /// The thank-you step timing out closes with `finished: true`. Idempotent.
    public func close(finished: Bool, dismissUI: Bool = true) {
        if let client = client {
            client.end(self, finished: finished, dismissUI: dismissUI)
        } else {
            _ = markClosed()
        }
    }

    /// First close wins.
    func markClosed() -> Bool {
        state.with { s in
            if s.closed { return false }
            s.closed = true
            return true
        }
    }

    private func save(_ answers: [String: RetainwiseValue], completed: Bool) {
        guard !isPreview, let client = client else { return }
        let body: JSONObject = [
            "id": .string(responseId), "survey_id": .string(survey.id), "version": .int(survey.version),
            "display_id": .string(displayId), "answers": .object(answers), "completed": .bool(completed),
            "locale": .string(survey.locale),
        ]
        let sid = survey.id, rid = responseId
        client.send("responses", body, kind: .response(id: rid)) { [weak client] result in
            if case .ok = result {
                client?.emit(completed ? .completed(surveyId: sid, responseId: rid) : .answered(surveyId: sid, responseId: rid))
            }
        }
    }

    static func isEmpty(_ v: RetainwiseValue?) -> Bool {
        switch v {
        case nil, .some(.null): return true
        case .some(.string(let s)): return s.isEmpty
        case .some(.array(let a)): return a.isEmpty
        default: return false
        }
    }
}
