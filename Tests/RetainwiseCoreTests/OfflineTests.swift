import Foundation
import Testing
@testable import RetainwiseCore

/// Answers that fail with a network error or 5xx are kept and retried with the same ids; 4xx never.
@Suite struct OfflineTests {
    let host = "https://api.example.test"

    /// A shown survey whose server is offline for responses until `online` is set.
    func setUp(storage: RetainwiseStorage, failure: MockServer.Reply = .offline) throws -> (MockServer, RetainwiseClient, FakePresenter, Locked<Bool>) {
        let server = MockServer()
        var payload = try Fixture.eligible("template_nps")
        if case .object(var sv)? = payload["survey"] { sv["delay_ms"] = 0; payload["survey"] = .object(sv) }
        let online = Locked(false)
        let served = Locked(false)
        let p0 = payload
        server.setHandler { r in
            switch r.path {
            case "surveys/eligible":
                let first = served.with { s -> Bool in defer { s = true }; return !s }
                return .json(200, first ? p0 : ["survey": .null])
            case "responses":
                return online.get() ? .json(200, ["id": r.body["id"] ?? .null, "completed": r.body["completed"] ?? .null]) : failure
            default:
                return .json(200, ["ok": true])
            }
        }
        let c = server.client(storage: storage, retryBase: 30)
        let p = FakePresenter()
        c.presenter = p
        return (server, c, p, online)
    }

    @Test func networkErrorsAreKeptAndRetriedWithTheSameId() async throws {
        let storage = MemoryStorage()
        let (server, c, p, online) = try setUp(storage: storage)
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { p.shown.count == 1 })
        let s = p.shown[0]
        s.answer(0, 4)
        s.answer(1, "Too slow")
        await c.waitForPendingRequests()
        #expect(server.requests("responses").count == 2)
        // Only the newest save is kept: it carries every answer.
        #expect(await c.unsentAnswerCount() == 1)
        let kept = try #require(storage.string("retainwise_pending"))
        #expect(kept.contains(s.responseId))
        #expect(kept.contains("Too slow"))

        online.with { $0 = true }
        c.flush()
        await c.waitForPendingRequests()
        let r = server.requests("responses")
        #expect(r.count == 3)
        #expect(r[2].body["id"]?.stringValue == s.responseId)
        #expect(r[2].body["completed"] == .bool(true))
        #expect(r[2].body["answers"] == .object(["score": 4, "reason": "Too slow"]))
        #expect(await c.unsentAnswerCount() == 0)
        #expect(storage.string("retainwise_pending") == nil)
    }

    @Test func serverErrorsAreKeptAndSentOnTheNextLaunch() async throws {
        let storage = MemoryStorage()
        let (server, c, p, _) = try setUp(storage: storage, failure: .json(503, ["error": ["code": "unavailable"]]))
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { p.shown.count == 1 })
        let s = p.shown[0]
        s.answer(0, 10)
        await c.waitForPendingRequests()
        #expect(await c.unsentAnswerCount() == 1)

        // Next launch: same storage, same key and host; the kept answer goes first, with the identity it had.
        let next = RetainwiseClient(storage: storage, urlSessionConfiguration: MockServer.configuration())
        next.configure(key: server.key, apiHost: host)
        await next.waitForPendingRequests()
        #expect(server.requests("responses").count == 2) // still 503: kept
        #expect(await next.unsentAnswerCount() == 1)

        let fixed = RetainwiseClient(storage: storage, urlSessionConfiguration: MockServer.configuration())
        server.setHandler { _ in .json(200, ["ok": true]) }
        fixed.configure(key: server.key, apiHost: host)
        await fixed.waitForPendingRequests()
        let last = try #require(server.requests("responses").last)
        #expect(last.body["id"]?.stringValue == s.responseId)
        #expect(last.body["anonymous_id"] == server.requests("responses")[0].body["anonymous_id"])
        #expect(await fixed.unsentAnswerCount() == 0)
    }

    @Test func clientErrorsAreNeverRetried() async throws {
        let storage = MemoryStorage()
        let (server, c, p, _) = try setUp(storage: storage, failure: .json(422, ["error": ["code": "invalid", "field": "answers.score"]]))
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { p.shown.count == 1 })
        p.shown[0].answer(0, 10)
        await c.waitForPendingRequests()
        #expect(await c.unsentAnswerCount() == 0)
        #expect(storage.string("retainwise_pending") == nil)
        c.flush()
        await c.waitForPendingRequests()
        #expect(server.requests("responses").count == 1)
    }

    @Test func keptAnswersGoOnlyToTheSameHost() async throws {
        let storage = MemoryStorage()
        let (server, c, p, _) = try setUp(storage: storage)
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { p.shown.count == 1 })
        p.shown[0].answer(0, 10)
        await c.waitForPendingRequests()
        #expect(await c.unsentAnswerCount() == 1)
        server.setHandler { _ in .json(200, ["ok": true]) }
        let eu = RetainwiseClient(storage: storage, urlSessionConfiguration: MockServer.configuration())
        eu.configure(key: server.key, apiHost: "https://api.eu.example.test")
        await eu.waitForPendingRequests()
        #expect(server.requests("responses").count == 1) // never sent to another region's host
        #expect(await eu.unsentAnswerCount() == 1)
    }

    @Test func unknownDisplayFallsBackToNoDisplay() async throws {
        let storage = MemoryStorage()
        let server = MockServer()
        server.setHandler { r in
            if r.path == "responses" && r.body["display_id"] != nil {
                return .json(422, ["error": ["code": "invalid", "message": "Unknown display for this visitor and survey.", "field": "display_id"]])
            }
            return .json(200, ["ok": true])
        }
        let c = server.client(storage: storage)
        let p = FakePresenter()
        c.presenter = p
        c.configure(key: server.key, apiHost: host)
        c.preview(try Fixture.survey("template_nps")) // previews never save…
        #expect(await eventually { p.shown.count == 1 })
        p.shown[0].answer(0, 8)
        await c.waitForPendingRequests()
        #expect(server.requests("responses").isEmpty)
        // …so drive a real save through the client directly.
        c.send("responses", ["id": "3f1c1f62-9b1e-4f5a-8a4c-1d2e3f4a5b6c", "survey_id": "s", "version": 1,
                             "display_id": "0b9d6c1a-1111-4222-8333-444455556666", "answers": ["score": 8], "completed": true],
               kind: .response(id: "3f1c1f62-9b1e-4f5a-8a4c-1d2e3f4a5b6c"))
        await c.waitForPendingRequests()
        let r = server.requests("responses")
        #expect(r.count == 2)
        #expect(r[1].body["display_id"] == nil)
        #expect(await c.unsentAnswerCount() == 0)
    }

    @Test func backoffDoubles() async {
        let w = Worker(storage: MemoryStorage(), log: Logger(), now: { Date() }, retryBase: 5, onWrongRegion: { _ in }, scheduler: { _ in })
        #expect(await w.backoff(1) == 5)
        #expect(await w.backoff(2) == 10)
        #expect(await w.backoff(4) == 40)
        #expect(await w.backoff(30) == 600)
    }
}
