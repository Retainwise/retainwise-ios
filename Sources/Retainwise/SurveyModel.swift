import SwiftUI
#if canImport(RetainwiseCore)
import RetainwiseCore
#endif

/// Drives the survey on screen: which step is showing, answering, the thank-you timer.
final class SurveyModel: ObservableObject {
    let session: SurveySession
    @Published private(set) var index: Int = 0
    @Published private(set) var isEnding = false
    /// Changes with every step, so each question gets fresh state (and the voice note of the last one is dropped).
    @Published private(set) var stepId = 0
    /// The measured height of the card's content, for the sheet's height (iOS 16+).
    @Published var contentHeight: CGFloat = 0
    /// Called when the content height changes (the presenter resizes the sheet).
    var onContentHeight: ((CGFloat) -> Void)?
    /// Opens button and redirect links. Set by the view from the environment.
    var openURL: ((URL) -> Void)?

    init(session: SurveySession) {
        self.session = session
        apply(session.firstStep(), initial: true)
    }

    var survey: Survey { session.survey }
    var question: Question { survey.questions[index] }
    func t(_ key: String) -> String { session.t(key) }
    func personal(_ s: String) -> String { session.personal(s) }
    var isLast: Bool { session.isLast(index) }
    var progress: String? { session.progress(index) }

    func mediaURL(_ asset: String?) -> URL? {
        guard let a = asset, a.range(of: "^[0-9a-f-]{36}$", options: .regularExpression) != nil else { return nil }
        return URL(string: session.mediaBaseURL + a)
    }

    /// An absolute link the app can open (a "/path" only makes sense on the customer's website).
    func link(_ q: Question) -> URL? {
        guard let u = q.safeURL, u.lowercased().hasPrefix("http") else { return nil }
        return URL(string: u)
    }

    func answer(_ value: RetainwiseValue?, voice: VoiceClip? = nil) {
        guard !session.isClosed else {
            if let v = voice { try? FileManager.default.removeItem(at: v.file) }
            return
        }
        apply(session.answer(index, value, voice: voice), initial: false)
    }

    func close() { session.close(finished: false) }

    func setHeight(_ h: CGFloat) {
        guard abs(h - contentHeight) > 0.5 else { return }
        contentHeight = h
        onContentHeight?(h)
    }

    private func apply(_ step: SurveySession.Step, initial: Bool) {
        switch step {
        case .question(let i):
            index = i
            isEnding = false
        case .ending(let i):
            index = i
            isEnding = true
            if initial {
                DispatchQueue.main.async { [weak self] in self?.ending(i) }
            } else {
                ending(i)
            }
        case .close:
            break // the session already asked the presenter to take the survey down
        }
        stepId += 1
    }

    /// An ending is on screen: `thanks` event, then it closes by itself (a redirect opens its link first).
    private func ending(_ i: Int) {
        session.showedEnding(i)
        let q = survey.questions[i]
        let s = session
        let delay = session.endingDelay(i)
        if q.type == .redirect, let url = link(q), !session.isPreview {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.openURL?(url) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { s.close(finished: true) }
    }
}
