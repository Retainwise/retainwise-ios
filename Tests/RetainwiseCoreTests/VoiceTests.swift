import Foundation
import Testing
@testable import RetainwiseCore

/// Voice notes: the recording follows its answer to the server, never holds anything up, and never stays on the phone.
@Suite struct VoiceTests {
    let host = "https://api.example.test"

    /// One phone: its storage, its folder of recordings, and the server it talks to.
    final class Phone: @unchecked Sendable {
        let server = MockServer()
        let storage = MemoryStorage()
        let folder: URL
        let presenter = FakePresenter()
        let online = Locked(true)
        /// The reply to an upload, and to a save (nil: 200 with a token for each voice note in it).
        let upload = Locked<MockServer.Reply>(.json(201, ["status": "pending"]))
        let save = Locked<MockServer.Reply?>(nil)
        let clock = Locked(Date())

        init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("rw-voice-test-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var payload = try Fixture.eligible("template_nps")
            if case .object(var sv)? = payload["survey"] { sv["delay_ms"] = 0; payload["survey"] = .object(sv) }
            let served = Locked(false), p0 = payload
            server.setHandler { [online, upload, save] r in
                if !online.get() { return .offline }
                switch r.path {
                case "surveys/eligible":
                    let first = served.with { s -> Bool in defer { s = true }; return !s }
                    return .json(200, first ? p0 : ["survey": .null])
                case "responses/voice":
                    return upload.get()
                case "responses":
                    if let s = save.get() { return s }
                    var tokens: [String: RetainwiseValue] = [:]
                    for (q, a) in r.body["answers"]?.objectValue ?? [:] where a.stringValue?.contains("Voice note (") == true { tokens[q] = "1700000000.tok_en-" }
                    var j: [String: RetainwiseValue] = ["id": r.body["id"] ?? .null]
                    if !tokens.isEmpty { j["voice"] = .object(tokens) }
                    return .json(200, j)
                default:
                    return .json(200, ["ok": true])
                }
            }
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func launch(delays: [TimeInterval] = [30]) -> RetainwiseClient {
            let c = server.client(storage: storage, retryBase: 30, now: { [clock] in clock.get() }, voiceDirectory: folder.appendingPathComponent("sdk"))
            c.voice.delays = delays
            c.presenter = presenter
            return c
        }

        /// The survey on screen, from a fresh launch.
        func survey(_ c: RetainwiseClient) async throws -> SurveySession {
            c.configure(key: server.key, apiHost: "https://api.example.test")
            #expect(await eventually { self.presenter.shown.count == 1 })
            return try #require(presenter.shown.first)
        }

        func recording(_ text: String = "sound") throws -> VoiceClip {
            let f = folder.appendingPathComponent(UUID().uuidString + ".m4a")
            try Data(("0000ftypM4A " + text).utf8).write(to: f)
            return VoiceClip(file: f, peaks: [0, 50, 100, 300, -4])
        }

        /// Every recording left anywhere on the phone.
        var files: [String] {
            (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".m4a") }
        }
        var uploads: [MockServer.Request] { server.requests("responses/voice") }
    }

    let note = RetainwiseValue.string("Voice note (0:12)")

    @Test func theRecordingFollowsItsSavedAnswer() async throws {
        let phone = try Phone()
        let c = phone.launch()
        let s = try await phone.survey(c)
        #expect(s.takesVoice(1))
        #expect(!s.takesVoice(0)) // the score has no voice
        s.answer(0, 4)
        s.answer(1, note, voice: try phone.recording("hello"))
        #expect(await eventually { c.unsentVoiceNoteCount == 0 })
        let u = try #require(phone.uploads.first)
        #expect(phone.uploads.count == 1)
        #expect(u.query == ["response": s.responseId, "question": "reason", "token": "1700000000.tok_en-", "peaks": "0,50,100,100,0"])
        #expect(u.headers["Content-Type"] == "audio/mp4")
        #expect(u.headers["X-Retainwise-Key"] == phone.server.key)
        #expect(u.headers["X-Retainwise-Client"] == "ios/0.2.0")
        #expect(String(decoding: u.data, as: UTF8.self) == "0000ftypM4A hello")
        #expect(phone.server.paths.lastIndex(of: "responses")! < phone.server.paths.firstIndex(of: "responses/voice")!)
        #expect(phone.files.isEmpty)
        #expect(phone.storage.string("retainwise_voice") == nil)
    }

    /// Closing after sending doesn't stop the upload; a slow one holds up neither answers nor checks.
    @Test func aSlowUploadHoldsNothingUp() async throws {
        let phone = try Phone()
        phone.server.latency["responses/voice"] = 1.5
        let c = phone.launch()
        let s = try await phone.survey(c)
        s.answer(0, 4)
        s.answer(1, note, voice: try phone.recording())
        s.close(finished: true)
        #expect(await eventually { !phone.uploads.isEmpty })
        c.track("went_on")
        await c.waitForPendingRequests()
        #expect(phone.server.paths.contains("track"))
        #expect(c.unsentVoiceNoteCount == 1) // still going up
        #expect(await eventually { c.unsentVoiceNoteCount == 0 })
        #expect(phone.files.isEmpty)
    }

    @Test func offlineTheRecordingWaitsForItsAnswerEvenAcrossLaunches() async throws {
        let phone = try Phone()
        let c = phone.launch()
        let s = try await phone.survey(c)
        phone.online.with { $0 = false }
        s.answer(0, 4)
        s.answer(1, note, voice: try phone.recording())
        await c.waitForPendingRequests()
        #expect(await c.unsentAnswerCount() == 1)
        #expect(phone.uploads.isEmpty)
        #expect(phone.files.count == 1)

        phone.online.with { $0 = true }
        let next = phone.launch() // the app was killed and opened again
        #expect(next.unsentVoiceNoteCount == 1)
        next.configure(key: phone.server.key, apiHost: host)
        #expect(await eventually { next.unsentVoiceNoteCount == 0 })
        #expect(await next.unsentAnswerCount() == 0)
        #expect(phone.uploads.count == 1)
        #expect(phone.uploads.first?.query["response"] == s.responseId)
        #expect(phone.files.isEmpty)
    }

    /// The reply to an earlier question's save has no token for this one: that is not a refusal.
    @Test func anEarlierSaveStillOnItsWayDoesNotDropTheRecording() async throws {
        let phone = try Phone()
        phone.server.latency["responses"] = 0.3
        let c = phone.launch()
        let s = try await phone.survey(c)
        s.answer(0, 4)
        s.answer(1, note, voice: try phone.recording())
        #expect(await eventually { phone.uploads.count == 1 && c.unsentVoiceNoteCount == 0 })
        #expect(s.takesVoice(1))
    }

    @Test func aFailedUploadIsTriedAgainAndThenSent() async throws {
        for failure in [MockServer.Reply.offline, .json(503, [:]), .json(429, [:])] {
            let phone = try Phone()
            phone.upload.with { $0 = failure }
            let c = phone.launch(delays: [0.05])
            let s = try await phone.survey(c)
            s.answer(0, 4)
            s.answer(1, note, voice: try phone.recording())
            #expect(await eventually { phone.uploads.count >= 3 })
            #expect(await c.unsentAnswerCount() == 0) // the answer itself is safe
            #expect(phone.files.count == 1)
            phone.upload.with { $0 = .json(201, [:]) }
            #expect(await eventually { c.unsentVoiceNoteCount == 0 })
            #expect(phone.files.isEmpty)
        }
    }

    @Test func afterAnHourItGivesUpAndDeletesTheRecording() async throws {
        let phone = try Phone()
        phone.upload.with { $0 = .json(503, [:]) }
        let c = phone.launch()
        let s = try await phone.survey(c)
        s.answer(0, 4)
        s.answer(1, note, voice: try phone.recording())
        #expect(await eventually { phone.uploads.count == 1 })
        phone.clock.with { $0 += 3700 }
        #expect(await eventually { c.flush(); return c.unsentVoiceNoteCount == 0 })
        #expect(phone.uploads.count == 1)
        #expect(phone.files.isEmpty)
    }

    @Test func aRefusedRecordingIsDeletedAndNotRetried() async throws {
        for (status, stillOffered) in [(403, true), (409, true), (413, false), (415, false)] {
            let phone = try Phone()
            phone.upload.with { $0 = .json(status, ["error": ["code": "no"]]) }
            let c = phone.launch(delays: [0.05])
            let s = try await phone.survey(c)
            s.answer(0, 4)
            s.answer(1, note, voice: try phone.recording())
            #expect(await eventually { phone.uploads.count == 1 && c.unsentVoiceNoteCount == 0 })
            try await Task.sleep(nanoseconds: 150_000_000)
            #expect(phone.uploads.count == 1)
            #expect(phone.files.isEmpty)
            #expect(s.takesVoice(1) == stillOffered)
        }
    }

    /// No token in the reply: the server isn't set up for recordings. People type from then on.
    @Test func aServerThatTakesNoRecordingsTurnsTheButtonOff() async throws {
        let phone = try Phone()
        phone.save.with { $0 = .json(200, ["ok": true]) }
        let c = phone.launch()
        let s = try await phone.survey(c)
        s.answer(0, 4)
        #expect(s.takesVoice(1))
        s.answer(1, note, voice: try phone.recording())
        #expect(await eventually { c.unsentVoiceNoteCount == 0 })
        #expect(phone.uploads.isEmpty)
        #expect(phone.files.isEmpty)
        #expect(!s.takesVoice(1))
    }

    @Test func aRefusedAnswerTakesItsRecordingWithIt() async throws {
        let phone = try Phone()
        phone.save.with { $0 = .json(422, ["error": ["code": "invalid", "field": "answers.reason"]]) }
        let c = phone.launch()
        let s = try await phone.survey(c)
        s.answer(0, 4)
        s.answer(1, note, voice: try phone.recording())
        #expect(await eventually { c.unsentVoiceNoteCount == 0 })
        #expect(phone.uploads.isEmpty)
        #expect(phone.files.isEmpty)
        #expect(s.takesVoice(1)) // says nothing about voice
    }

    @Test func aPreviewSendsNothingAndKeepsNothing() async throws {
        let phone = try Phone()
        let s = SurveySession.preview(try Fixture.survey("template_nps"))
        s.answer(0, 4)
        s.answer(1, note, voice: try phone.recording())
        #expect(phone.files.isEmpty)
        #expect(phone.server.requests.isEmpty)
    }

    /// Killed while recording, or while the answer was on its way: nothing can send those, so they go at the next launch.
    @Test func leftoversGoAtTheNextLaunch() async throws {
        let phone = try Phone()
        let sdk = phone.folder.appendingPathComponent("sdk")
        try FileManager.default.createDirectory(at: sdk, withIntermediateDirectories: true)
        for n in ["retainwise-voice-abandoned.m4a", "retainwise-voice-lost.m4a"] { try Data("x".utf8).write(to: sdk.appendingPathComponent(n)) }
        let lost = VoiceUploads.Item(response: "lost", question: "q", file: "retainwise-voice-lost.m4a", peaks: [], host: host, key: phone.server.key, created: Date().timeIntervalSince1970)
        phone.storage.set(String(decoding: try JSONEncoder().encode([lost]), as: UTF8.self), for: "retainwise_voice")
        let c = phone.launch()
        #expect(c.unsentVoiceNoteCount == 0)
        #expect(phone.files.isEmpty)
    }

    @Test func aPlaceholderNeverPromisesAVoiceNoteThatCantBeLeft() {
        let own = "Type, or record a voice note"
        #expect(Strings.placeholder(own, voice: true, fallback: "Type your answer") == own)
        #expect(Strings.placeholder(own, voice: false, fallback: "Type your answer") == "Type your answer")
        #expect(Strings.placeholder("A sentence or two", voice: false, fallback: "Type your answer") == "A sentence or two")
        #expect(Strings.placeholder(nil, voice: true, fallback: "Type your answer") == "Type your answer")
    }
}
