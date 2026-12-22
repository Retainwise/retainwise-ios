import Foundation
import Testing
@testable import RetainwiseCore

/// A survey from the server, through the presenter, answered and closed: displays, responses, dismiss, events.
@Suite struct SurveyFlowTests {
    let host = "https://api.example.test"

    /// `delayMs` replaces the payload's delay so tests stay quick; `onlyOnShow` serves it only to show(survey:).
    func setUp(_ fixture: String, delayMs: Int = 0, onlyOnShow: Bool = false) throws -> (MockServer, RetainwiseClient, FakePresenter, EventLog) {
        let server = MockServer()
        var payload = try Fixture.eligible(fixture)
        if case .object(var sv)? = payload["survey"] {
            sv["delay_ms"] = .int(delayMs)
            payload["survey"] = .object(sv)
        }
        let served = Locked(false)
        let p0 = payload
        server.setHandler { r in
            guard r.path == "surveys/eligible" else { return .json(200, ["ok": true]) }
            if onlyOnShow && r.body["show"] == nil { return .json(200, ["survey": .null]) }
            // Serve the survey once, like a real throttle would.
            let first = served.with { s -> Bool in defer { s = true }; return !s }
            return .json(200, first ? p0 : ["survey": .null])
        }
        let c = server.client()
        let p = FakePresenter()
        c.presenter = p
        let events = EventLog()
        c.on { events.add($0) }
        return (server, c, p, events)
    }

    @Test func npsSurveyEndToEnd() async throws {
        let (server, c, p, events) = try setUp("template_nps", delayMs: 1200)
        c.configure(key: server.key, apiHost: host)
        c.identify(userId: "u_1", traits: ["first_name": "Ada"])
        // The survey waits for its delay_ms before showing.
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(p.shown.isEmpty)
        #expect(await eventually(3) { p.shown.count == 1 })
        let s = p.shown[0]
        #expect(s.mediaBaseURL == host + "/media/")
        #expect(await eventually { server.requests("displays").count == 1 })
        let d = server.requests("displays")[0].body
        #expect(d["id"]?.stringValue == s.displayId)
        #expect(d["survey_id"]?.stringValue == s.survey.id)
        #expect(d["version"] == .int(1))
        #expect(d["user_id"]?.stringValue == "u_1")
        #expect(d["platform"]?.stringValue == "ios")

        #expect(s.firstStep() == .question(0))
        #expect(s.progress(0) == "1 of 2")
        #expect(!s.isLast(0))
        #expect(s.answer(0, 9) == .question(1))
        #expect(s.isLast(1))
        #expect(s.answer(1, .string(Strings.voiceAnswer(typed: "Fast", seconds: 12))) == .ending(2))
        s.showedEnding(2)
        #expect(s.endingDelay(2) == 4)
        #expect(s.isDone)
        s.close(finished: true) // the thank-you timed out

        #expect(await eventually { server.requests("responses").count == 2 })
        let r = server.requests("responses")
        #expect(r[0].body["id"] == r[1].body["id"]) // one response id, saved after each question
        #expect(r[0].body["id"]?.stringValue == s.responseId)
        #expect(r[0].body["completed"] == .bool(false))
        #expect(r[0].body["answers"] == .object(["score": 9]))
        #expect(r[1].body["completed"] == .bool(true))
        #expect(r[1].body["answers"] == .object(["score": 9, "reason": "Fast\n\nVoice note (0:12)"]))
        #expect(r[1].body["display_id"]?.stringValue == s.displayId)
        #expect(r[1].body["locale"]?.stringValue == "en")
        #expect(r[1].body["platform"]?.stringValue == "ios")
        #expect(r[1].body["device"]?.stringValue == "phone")
        #expect(server.requests("displays/dismiss").isEmpty) // finished: never a dismiss
        #expect(await eventually { p.dismissed == 1 })

        #expect(await eventually { events.events.count == 5 })
        let sid = s.survey.id, rid = s.responseId
        // answered / completed fire when the server has the answers, so they may come after thanks and closed.
        let e = events.events
        #expect(e.first == .shown(surveyId: sid))
        #expect(Set(e.map(\.kind)) == Set(RetainwiseEvent.Kind.allCases))
        #expect(e.firstIndex(of: .answered(surveyId: sid, responseId: rid))! < e.firstIndex(of: .completed(surveyId: sid, responseId: rid))!)
        #expect(e.firstIndex(of: .thanks(surveyId: sid))! < e.firstIndex(of: .closed(surveyId: sid, completed: true))!)
    }

    @Test func closingUnfinishedSendsDismiss() async throws {
        let (server, c, p, events) = try setUp("kitchen_sink")
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { p.shown.count == 1 })
        let s = p.shown[0]
        #expect(s.personal(s.survey.questions[0].text) == "Hi there, how likely are you to recommend us?")
        #expect(s.answer(0, 3) == .question(s.flow.index(of: "why_low")!))
        s.close(finished: false) // the close button
        s.close(finished: false) // twice is harmless
        #expect(await eventually { server.requests("displays/dismiss").count == 1 })
        #expect(server.requests("displays/dismiss")[0].body["id"]?.stringValue == s.displayId)
        #expect(await eventually { events.events.contains(.closed(surveyId: s.survey.id, completed: false)) })
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(server.requests("displays/dismiss").count == 1)
        #expect(s.isClosed)
    }

    @Test func closeFromCodeIsNotADismiss() async throws {
        let (server, c, p, _) = try setUp("template_ces", onlyOnShow: true)
        c.configure(key: server.key, apiHost: host)
        c.show(survey: "ces")
        #expect(await eventually { p.shown.count == 1 })
        c.close()
        await c.waitForPendingRequests()
        #expect(await eventually { p.dismissed == 1 })
        #expect(server.requests("displays/dismiss").isEmpty)
        // show() asked with the key; the delay is the server's (0 for show).
        #expect(server.requests("surveys/eligible").contains { $0.body["show"]?.stringValue == "ces" })
    }

    @Test func resetClosesWithTheOldIdentity() async throws {
        let (server, c, p, _) = try setUp("template_ces")
        c.configure(key: server.key, apiHost: host)
        c.identify(userId: "leaving")
        #expect(await eventually { p.shown.count == 1 })
        c.reset()
        #expect(await eventually { server.requests("displays/dismiss").count == 1 })
        #expect(server.requests("displays/dismiss")[0].body["user_id"]?.stringValue == "leaving")
    }

    @Test func multiContactAndSkips() async throws {
        let s = SurveySession.preview(try Fixture.survey("kitchen_sink"), traits: ["name": "Grace Hopper"])
        #expect(s.personal(s.survey.questions[11].text) == "Thank you, Grace!")
        let i = { (id: String) in s.flow.index(of: id)! }
        #expect(s.answer(i("score"), 10) == .question(i("love")))
        #expect(s.answer(i("love"), ["speed", "support"]) == .question(i("review")))
        #expect(s.answer(i("review"), true) == .question(i("ease")))
        #expect(s.answer(i("ease"), 7) == .question(i("stars")))
        #expect(s.answer(i("stars"), nil) == .question(i("effort"))) // skipped
        #expect(s.answers["stars"] == nil)
        #expect(s.answer(i("effort"), 6) == .question(i("plan")))
        #expect(s.answer(i("plan"), "pro") == .question(i("again")))
        #expect(s.answer(i("again"), "yes") == .question(i("reach")))
        #expect(s.answer(i("reach"), ["email": "grace@example.com"]) == .question(i("note")))
        #expect(s.answer(i("note"), nil) == .ending(i("thanks")))
        #expect(s.isDone)
        #expect(s.answers.count == 8)
        #expect(s.progress(i("reach")) == "10 of 11")
        #expect(s.progress(i("thanks")) == nil)
    }

    @Test func autoShowOffOnlyShowsOnRequest() async throws {
        let (server, c, p, _) = try setUp("template_ces")
        c.configure(key: server.key, apiHost: host, options: RetainwiseOptions(autoShow: false))
        #expect(await eventually { server.requests("surveys/eligible").count == 1 })
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(p.shown.isEmpty)
    }

    @Test func aRefusedPresentationIsTriedAgain() async throws {
        let (server, c, p, _) = try setUp("template_ces")
        p.accept = false // the app is not ready to show anything yet
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { server.requests("surveys/eligible").count == 1 })
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(server.requests("displays").isEmpty)
        p.accept = true
        #expect(await eventually(3) { p.shown.count == 1 })
        #expect(await eventually { server.requests("displays").count == 1 }) // recorded only once it is on screen
    }

    @Test func delegateGetsEvents() async throws {
        final class D: RetainwiseDelegate, @unchecked Sendable {
            var shown: [String] = []
            var closed: [Bool] = []
            func retainwiseDidShowSurvey(_ surveyId: String) { shown.append(surveyId) }
            func retainwiseDidCloseSurvey(surveyId: String, completed: Bool) { closed.append(completed) }
        }
        let (server, c, p, _) = try setUp("template_ces")
        let d = D()
        c.delegate = d
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { p.shown.count == 1 })
        p.shown[0].close(finished: false)
        #expect(await eventually { d.closed == [false] })
        #expect(d.shown.count == 1)
    }
}
