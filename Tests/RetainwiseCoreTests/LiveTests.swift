import Foundation
import Testing
@testable import RetainwiseCore

/// Against the local dev server. Off unless RETAINWISE_LIVE=1:
///
///     php -S 127.0.0.1:8341 -t public public/index.php        (from the repository root, with .env)
///     RETAINWISE_LIVE=1 RETAINWISE_KEY=pk_test_… swift test --filter LiveTests
///
/// RETAINWISE_API defaults to http://127.0.0.1:8341. RETAINWISE_KEY defaults to the staging key from
/// `php bin/keys.php show` (read from the repository root), RETAINWISE_SURVEY to `nps`.
/// The voice note test needs RETAINWISE_VOICE_FILE (an .m4a, sent as it is) and RETAINWISE_MOBILE_SURVEY (the key of a
/// survey for mobile apps: a score, then an open question that takes voice notes).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["RETAINWISE_LIVE"] == "1"), .serialized)
struct LiveTests {
    let env = ProcessInfo.processInfo.environment
    var host: String { env["RETAINWISE_API"] ?? "http://127.0.0.1:8341" }
    var surveyKey: String { env["RETAINWISE_SURVEY"] ?? "nps" }

    func key() throws -> String {
        if let k = env["RETAINWISE_KEY"], !k.isEmpty { return k }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardized
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["php", "bin/keys.php", "show"]
        p.currentDirectoryURL = root
        let pipe = Pipe()
        p.standardOutput = pipe
        try p.run()
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard let r = out.range(of: #"pk_test_[A-Za-z0-9]{24}"#, options: .regularExpression) else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSLocalizedDescriptionKey: "no pk_test key: set RETAINWISE_KEY"])
        }
        return String(out[r])
    }

    /// Sends one request through the client's queue and returns the server's answer.
    func call(_ c: RetainwiseClient, _ path: String, _ body: [String: RetainwiseValue], kind: Job.Kind = .plain) async -> APIResult {
        await withCheckedContinuation { (cont: CheckedContinuation<APIResult, Never>) in
            c.send(path, body, kind: kind) { cont.resume(returning: $0) }
        }
    }

    func isOK(_ r: APIResult) -> Bool { if case .ok = r { return true }; return false }

    @Test func collectCallsAndMobileEligibility() async throws {
        let c = RetainwiseClient(storage: MemoryStorage())
        c.configure(key: try key(), apiHost: host, options: RetainwiseOptions(debug: true, autoShow: false))
        let user = "ios_live_" + String(Int(Date().timeIntervalSince1970))
        c.identify(userId: user, traits: ["email": .string("\(user)@example.com"), "first_name": "Ada", "plan": "pro"])
        await c.waitForPendingRequests()

        #expect(isOK(await call(c, "identify", ["attributes": ["sdk": "ios"]])))
        #expect(isOK(await call(c, "track", ["event": "ios_sdk_live", "properties": ["n": 1]])))
        #expect(isOK(await call(c, "group", ["account_id": "acc_ios_live", "traits": ["name": "iOS live"]])))

        let r = await call(c, "surveys/eligible", ["platform": "ios", "screen": "Settings", "app_version": "1.0", "os_version": "17.4", "device": "phone", "locale": "en"])
        switch r {
        case .ok(let j):
            #expect(j.keys.contains("survey"), "mobile eligibility answers")
            print("[live] mobile eligibility:", j["survey"]?.isNull == false ? "a survey" : "no survey", j["debug"].map { "\($0)" } ?? "")
        case .failed(422, _, let msg, let field) where ["platform", "screen", "app_version", "os_version", "device"].contains(field ?? ""):
            // The server's mobile fields (branch sdk/server) are not merged yet: nothing more to check here.
            print("[live] skipped mobile eligibility: \(msg ?? "unknown field")")
        default:
            Issue.record("eligible: \(r)")
        }
    }

    /// A real survey from the server (asked for the web way, which works before the mobile fields are merged),
    /// answered through SurveySession: the server checks every answer's shape.
    @Test func answersAreAcceptedByTheServer() async throws {
        let c = RetainwiseClient(storage: MemoryStorage())
        c.configure(key: try key(), apiHost: host, options: RetainwiseOptions(debug: true, autoShow: false))
        c.identify(userId: "ios_live_answers_" + String(Int(Date().timeIntervalSince1970)), traits: ["first_name": "Ada"])
        await c.waitForPendingRequests()
        // The seeded surveys are web surveys: fetch one the web way, then show and answer it as the app does.
        let r = await call(c, "surveys/eligible", ["platform": "web", "url": "https://staging.tidewell.com/", "show": .string(surveyKey), "force": true, "locale": "en"])
        guard case .ok(let j) = r, let raw = j["survey"], !raw.isNull else {
            print("[live] no survey \(surveyKey) to answer; skipped")
            return
        }
        let survey = try JSONDecoder().decode(Survey.self, from: JSONEncoder().encode(raw))
        let session = SurveySession(survey: survey, client: c, traits: ["first_name": "Ada"], mediaBaseURL: host + "/media/", preview: false)
        #expect(isOK(await call(c, "displays", ["id": .string(session.displayId), "survey_id": .string(survey.id), "version": .int(survey.version)])))

        var step = session.firstStep()
        var answered = 0
        while case .question(let i) = step {
            step = session.answer(i, LiveTests.sample(survey.questions[i]))
            answered += 1
        }
        await c.waitForPendingRequests()
        print("[live] \(surveyKey): answered \(answered) of", survey.questions.map(\.type.raw).joined(separator: ","))
        #expect(answered > 0)
        #expect(await c.unsentAnswerCount() == 0)
        // The same response id again, now complete: the server says it is complete (idempotent).
        let again = await call(c, "responses", ["id": .string(session.responseId), "survey_id": .string(survey.id), "version": .int(survey.version),
                                                "answers": .object(session.answers), "completed": true], kind: .response(id: session.responseId))
        if case .ok(let body) = again {
            #expect(body["completed"] == .bool(true))
        } else {
            Issue.record("responses: \(again)")
        }
    }

    /// The whole way: the survey as an app gets it, the answer saved, then the recording taken by the server.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RETAINWISE_VOICE_FILE"] != nil))
    func aVoiceNoteReachesTheServer() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rw-live-\(UUID().uuidString).m4a")
        try FileManager.default.copyItem(atPath: env["RETAINWISE_VOICE_FILE"]!, toPath: file.path)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rw-live-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = RetainwiseClient(storage: MemoryStorage(), voiceDirectory: folder)
        let lines = Locked<[String]>([])
        c.log.sink = { l in lines.with { $0.append(l) } }
        let p = FakePresenter()
        c.presenter = p
        c.configure(key: try key(), apiHost: host, options: RetainwiseOptions(debug: true, autoShow: false))
        c.identify(userId: "ios_live_voice_" + String(Int(Date().timeIntervalSince1970)), traits: ["name": "Dana Reyes"])
        c.screen("Settings")
        c.show(survey: env["RETAINWISE_MOBILE_SURVEY"] ?? "", force: true)
        #expect(await eventually(5) { p.shown.count == 1 })
        let s = try #require(p.shown.first)
        s.answer(0, 4)
        #expect(s.takesVoice(1))
        s.answer(1, .string(Strings.voiceAnswer(typed: "Too slow", seconds: 6)), voice: VoiceClip(file: file, peaks: [10, 60, 100, 40]))
        s.answer(2, "That is all")
        #expect(await eventually(10) { c.unsentVoiceNoteCount == 0 })
        #expect(lines.get().contains { $0.contains("voice note: sent") }, "\(lines.get().suffix(5))")
        #expect((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true)
        print("[live] voice note sent for response", s.responseId)
    }

    /// A valid answer for each question type.
    static func sample(_ q: Question) -> RetainwiseValue? {
        switch q.type {
        case .nps: return 9
        case .rating: return .int(q.scale)
        case .stars: return 4
        case .ces: return 6
        case .single: return q.options.first.map { .string($0.id) }
        case .multi: return .array(q.options.prefix(2).map { .string($0.id) })
        case .yesno: return "yes"
        case .text, .other: return .string(Strings.voiceAnswer(typed: "Live from the iOS SDK", seconds: 7))
        case .contact:
            var o: [String: RetainwiseValue] = [:]
            for f in q.fields { o[f] = f == "email" ? "ada@example.com" : f == "phone" ? "+1 555 0100" : "Ada" }
            return .object(o)
        case .button: return true
        case .message, .thanks, .redirect: return nil
        }
    }
}
