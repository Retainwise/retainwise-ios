import Foundation

/// The engine behind `Retainwise`: ids, the request queue, eligibility checks and the survey on screen.
/// Every method is safe from any thread and never throws. Apps use the `Retainwise` facade; tests make their own.
public final class RetainwiseClient: @unchecked Sendable {
    public static let shared = RetainwiseClient()

    public static let defaultHost = "https://api.retainwise.io"

    struct State {
        var configured = false
        var off = false
        var key = ""
        var host = ""
        var options = RetainwiseOptions()
        var anon = ""
        var user: String?
        var userHash: String?
        var traits: [String: RetainwiseValue] = [:]
        var language: String?
        var country: String?
        var screen: String?
        var current: Current?
        var token = 0
        var early: [@Sendable () -> Void] = []
        var recheck: Task<Void, Never>?
        var presenter: SurveyPresenting?
        weak var delegate: RetainwiseDelegate?
        var handlers: [UUID: (RetainwiseEvent.Kind?, (RetainwiseEvent) -> Void)] = [:]
    }

    enum Current {
        /// A survey arrived and waits for its delay.
        case pending(Int)
        case showing(SurveySession)
    }

    let state = Locked(State())
    let storage: RetainwiseStorage
    let log = Logger()
    let queue: RequestQueue
    let voice: VoiceUploads
    private let sessionConfiguration: URLSessionConfiguration?
    private let now: @Sendable () -> Date
    private let languages: @Sendable () -> [String]
    private let deviceInfo = Locked(DeviceInfo.current)

    /// - Parameters:
    ///   - storage: where ids and unsent answers live (a UserDefaults suite of its own by default).
    ///   - urlSessionConfiguration: for tests (a mock URLProtocol) or proxies.
    ///   - retryBase: first retry delay for unsent answers, doubling up to 10 minutes.
    ///   - voiceDirectory: where recordings wait to be sent (a folder of its own in the app's caches by default).
    public init(storage: RetainwiseStorage = UserDefaultsStorage(),
                urlSessionConfiguration: URLSessionConfiguration? = nil,
                retryBase: TimeInterval = 5,
                now: @escaping @Sendable () -> Date = { Date() },
                languages: @escaping @Sendable () -> [String] = { Locale.preferredLanguages },
                voiceDirectory: URL? = nil) {
        self.storage = storage
        self.sessionConfiguration = urlSessionConfiguration
        self.now = now
        self.languages = languages
        let log = self.log
        let box = WeakClient()
        let voice = VoiceUploads(storage: storage, directory: voiceDirectory ?? VoiceUploads.defaultDirectory, log: log, now: now)
        self.voice = voice
        queue = RequestQueue(storage: storage, log: log, now: now, retryBase: retryBase,
                             onAnswer: { id, body, result in voice.answered(response: id, body: body, result: result) }) { message in
            log.warn(message)
            box.client?.state.with { $0.off = true } // the key's data lives in another region: stop sending
        }
        box.client = self
    }

    // MARK: settings

    /// The device facts sent with eligibility checks. The UI target fills in phone or tablet.
    public var device: DeviceInfo {
        get { deviceInfo.get() }
        set { deviceInfo.with { $0 = newValue } }
    }

    public var presenter: SurveyPresenting? {
        get { state.get().presenter }
        set { state.with { $0.presenter = newValue } }
    }

    public var delegate: RetainwiseDelegate? {
        get { state.get().delegate }
        set { state.with { $0.delegate = newValue } }
    }

    public var isConfigured: Bool { state.get().configured }

    /// The anonymous id (`a_` + 32 hex) once configured.
    public var anonymousId: String? { let s = state.get(); return s.configured ? s.anon : nil }
    public var userId: String? { state.get().user }

    // MARK: public calls

    /// Start the SDK with your publishable key (`pk_live_…` or `pk_test_…`) and your data region's host.
    public func configure(key: String, apiHost: String = RetainwiseClient.defaultHost, options: RetainwiseOptions = RetainwiseOptions()) {
        guard key.range(of: #"^pk_(live|test)_\w+$"#, options: .regularExpression) != nil else {
            log.warn("configure needs your publishable key (pk_...)")
            return
        }
        guard let host = RetainwiseClient.normalizeHost(apiHost) else {
            log.warn("apiHost must be an https address, like https://api.retainwise.io")
            return
        }
        let early: [@Sendable () -> Void]? = state.with { s in
            if s.configured { return nil }
            s.configured = true
            s.key = key
            s.host = host
            s.options = options
            if let a = storage.string(Keys.anon), Ids.isAnonymous(a) {
                s.anon = a
            } else {
                s.anon = Ids.anonymous()
                storage.set(s.anon, for: Keys.anon)
            }
            s.user = storage.string(Keys.user)
            s.userHash = s.user != nil ? storage.string(Keys.userHash) : nil
            if let j = storage.string(Keys.set)?.data(using: .utf8),
               let o = try? JSONDecoder().decode([String: String].self, from: j) {
                s.language = o["language"]
                s.country = o["country"]
            }
            let e = s.early
            s.early = []
            return e
        }
        guard let replay = early else {
            log.log("already configured")
            return
        }
        log.debug = options.debug
        log.log("configured", host)
        queue.enqueue(.setup(APIClient(configuration: sessionConfiguration, timeout: options.timeout), host: host, key: key))
        queue.enqueue(.flush(force: true)) // answers kept from an earlier launch
        voice.setup(APIClient(configuration: sessionConfiguration, timeout: VoiceUploads.timeout), host: host, key: key)
        for call in replay { call() }
        // After the rest of this turn's calls (identify, track) are queued, like the widget's setTimeout(check, 0).
        DispatchQueue.main.async { [weak self] in self?.check() }
    }

    /// Who is using the app (call at log in). `userHash`: HMAC-SHA256 hex of the user id with your identity secret,
    /// made on your server. Traits `email` and `name` are stored on the person; the rest become attributes.
    public func identify(userId: String?, traits: [String: RetainwiseValue] = [:], userHash: String? = nil) {
        run { [self] in
            let t = RetainwiseValue.flat(traits)
            var attrs: [String: RetainwiseValue] = [:]
            var body: JSONObject = [:]
            for (k, v) in t {
                if ["id", "user_id", "user_hash", "userHash"].contains(k) { continue }
                if k == "email" || k == "name" {
                    if case .string = v { body[k] = v }
                } else {
                    attrs[k] = v
                }
            }
            body["attributes"] = .object(attrs)
            state.with { s in
                s.traits = t // in memory only, for personal text like {{first_name | there}}
                if let id = userId, !id.isEmpty {
                    s.user = String(id.prefix(128))
                    storage.set(s.user, for: Keys.user)
                    let h = userHash.flatMap { $0.range(of: "^[0-9a-fA-F]{64}$", options: .regularExpression) != nil ? $0 : nil }
                    s.userHash = h
                    storage.set(h, for: Keys.userHash)
                }
            }
            send("identify", body)
        }
    }

    /// Something the person did. May show a survey that waits for this event.
    public func track(_ name: String, properties: [String: RetainwiseValue] = [:]) {
        run { [self] in
            guard name.range(of: #"^[A-Za-z0-9_.:\- ]{1,64}$"#, options: .regularExpression) != nil else {
                log.warn("track: event names are 1 to 64 letters, digits, spaces and _ . : -")
                return
            }
            let p = RetainwiseValue.flat(properties)
            send("track", ["event": .string(name), "properties": .object(p)])
            check(event: name, properties: p)
        }
    }

    /// The screen the person is on (matched by the survey's screen rules). Checks for a survey.
    public func screen(_ name: String) {
        run { [self] in
            let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
            guard !n.isEmpty else { return }
            state.with { $0.screen = n }
            check()
        }
    }

    /// Put the person in a company (account), with its traits.
    public func group(id: String, traits: [String: RetainwiseValue] = [:]) {
        run { [self] in
            guard !id.isEmpty else { return }
            var t = RetainwiseValue.flat(traits)
            t["id"] = nil
            send("group", ["account_id": .string(String(id.prefix(128))), "traits": .object(t)])
        }
    }

    /// Facts the app knows better than the device: the person's language and country (ISO 3166 alpha-2).
    /// nil leaves a value as it is; an empty string clears it.
    public func set(language: String? = nil, country: String? = nil) {
        run { [self] in
            state.with { s in
                if let c = country {
                    s.country = c.range(of: "^[A-Za-z]{2}$", options: .regularExpression) != nil ? c.uppercased() : nil
                }
                if let l = language {
                    s.language = l.range(of: #"^[a-zA-Z]{2,3}([_-]\w{2,8})?$"#, options: .regularExpression) != nil ? l : nil
                }
                var o: [String: String] = [:]
                o["language"] = s.language
                o["country"] = s.country
                if let d = try? JSONEncoder().encode(o) { storage.set(String(data: d, encoding: .utf8), for: Keys.set) }
            }
        }
    }

    /// Open a survey from code by its key or id. Its trigger and delay are skipped; who it is for and how often
    /// still apply. `force` skips every rule, on the test key or in development only.
    public func show(survey key: String, force: Bool = false) {
        run { [self] in
            guard !key.isEmpty else { return }
            if state.get().current != nil { log.log("show: a survey is already open"); return }
            check(want: (String(key.prefix(64)), force))
        }
    }

    /// Close the survey on screen without counting it as dismissed by the person.
    public func close() {
        run { [self] in closeCurrent(finished: true) }
    }

    /// Log out: forget the user id, start a new anonymous id.
    public func reset() {
        run { [self] in
            closeCurrent(finished: false)
            state.with { s in
                s.user = nil
                s.userHash = nil
                s.traits = [:]
                s.anon = Ids.anonymous()
                s.recheck?.cancel()
                s.recheck = nil
            }
            storage.set(nil, for: Keys.user)
            storage.set(nil, for: Keys.userHash)
            storage.set(state.get().anon, for: Keys.anon)
            storage.set(nil, for: Keys.first)
            storage.set(nil, for: Keys.session)
        }
    }

    /// Show a survey payload without saving anything: for previews and design checks.
    public func preview(_ survey: Survey, traits: [String: RetainwiseValue]? = nil) {
        DispatchQueue.main.async { [self] in
            closeCurrent(finished: true)
            let s = state.get()
            let base = (s.host.isEmpty ? RetainwiseClient.defaultHost : s.host) + "/media/"
            let session = SurveySession(survey: survey, client: self, traits: traits ?? s.traits, mediaBaseURL: base, preview: true)
            guard let p = s.presenter else { log.warn("preview: no presenter (import Retainwise and call configure)"); return }
            state.with { $0.current = .showing(session) }
            if !p.present(session) { state.with { $0.current = nil } }
        }
    }

    /// Listen to survey events (on the main thread). `kind` nil = every event.
    @discardableResult
    public func on(_ kind: RetainwiseEvent.Kind? = nil, _ handler: @escaping (RetainwiseEvent) -> Void) -> RetainwiseSubscription {
        let id = UUID()
        state.with { $0.handlers[id] = (kind, handler) }
        return RetainwiseSubscription(id: id)
    }

    public func off(_ subscription: RetainwiseSubscription) {
        state.with { $0.handlers[subscription.id] = nil }
    }

    /// Try to send answers kept while offline now (the UI target calls this when the app comes to the foreground).
    public func flush() {
        guard state.get().configured else { return }
        queue.enqueue(.flush(force: true))
        voice.start()
    }

    /// Waits until every request queued so far has been sent (or failed). For tests and app shutdown hooks.
    public func waitForPendingRequests() async {
        await queue.drain()
    }

    /// How many answers are kept for a retry.
    public func unsentAnswerCount() async -> Int { await queue.pendingCount() }

    /// How many voice notes are still on the phone, waiting to be sent.
    public var unsentVoiceNoteCount: Int { voice.count }

    // MARK: internals

    /// Takes over a recording: it is sent once its answer is saved, or deleted when nothing can be sent.
    func keep(_ clip: VoiceClip, response: String, question: String) {
        let s = state.get()
        guard s.configured, !s.off else { try? FileManager.default.removeItem(at: clip.file); return }
        voice.add(clip, response: response, question: question, host: s.host, key: s.key)
    }

    /// Before configure: queue the call (replayed in order). After a wrong-region answer: drop it.
    private func run(_ f: @escaping @Sendable () -> Void) {
        let now: Bool = state.with { s in
            if !s.configured {
                if s.early.count < 100 { s.early.append(f) }
                return false
            }
            return !s.off
        }
        if now { f() }
    }

    /// Stamps who is asking now (not when the request runs), and the app facts every collect call carries
    /// (`platform`, the current `screen`, `app_version`, `os_version`, `device`), then queues the request.
    func send(_ path: String, _ body: JSONObject, kind: Job.Kind = .plain, completion: (@Sendable (APIResult) -> Void)? = nil) {
        var b = body
        let d = device
        let ok: Bool = state.with { s in
            guard s.configured, !s.off else { return false }
            if b["platform"] == nil { b["platform"] = .string(d.platform) }
            if b["screen"] == nil, let sc = s.screen { b["screen"] = .string(sc) }
            if let a = d.appVersion, !a.isEmpty, b["app_version"] == nil { b["app_version"] = .string(a) }
            if !d.osVersion.isEmpty, b["os_version"] == nil { b["os_version"] = .string(d.osVersion) }
            if b["device"] == nil { b["device"] = .string(d.device) }
            b["anonymous_id"] = .string(s.anon)
            if let u = s.user {
                b["user_id"] = .string(u)
                if let h = s.userHash { b["user_hash"] = .string(h) }
            }
            return true
        }
        guard ok else { return }
        queue.enqueue(.post(path: path, body: b, kind: kind, completion: completion))
    }

    /// Seconds since a stored start; a visit (session) restarts after `gap` seconds without activity.
    private func age(_ key: String, gap: TimeInterval?) -> Int {
        let t = now().timeIntervalSince1970 * 1000
        var start = t
        if let s = storage.string(key)?.data(using: .utf8), let o = try? JSONDecoder().decode([String: Double].self, from: s),
           let st = o["s"], let last = o["l"], gap == nil || t - last <= gap! * 1000 {
            start = st
        }
        if let d = try? JSONEncoder().encode(["s": start, "l": t]) { storage.set(String(data: d, encoding: .utf8), for: key) }
        return max(0, Int(((t - start) / 1000).rounded()))
    }

    static func validLocale(_ l: String) -> Bool {
        l.count <= 16 && l.range(of: #"^[A-Za-z]{2,3}([_-][A-Za-z0-9]{2,8})*$"#, options: .regularExpression) != nil
    }

    /// The eligibility check: which survey (if any) to show now.
    func check(event: String? = nil, properties: [String: RetainwiseValue]? = nil, want: (String, Bool)? = nil) {
        let s = state.get()
        guard s.configured, !s.off else { return }
        var body: JSONObject = [:] // platform, screen and the app facts are added by send()
        let preferred = languages().filter { RetainwiseClient.validLocale($0) }
        var locale = s.language ?? s.options.locale ?? preferred.first ?? "en"
        if !RetainwiseClient.validLocale(locale) { locale = String(locale.prefix(2)) }
        if !RetainwiseClient.validLocale(locale) { locale = "en" }
        body["locale"] = .string(locale)
        let langs = s.language.map { [$0] } ?? preferred
        body["languages"] = .array(langs.filter { RetainwiseClient.validLocale($0) }.prefix(5).map { .string($0) })
        body["session_age"] = .int(age(Keys.session, gap: 1800))
        body["first_seen_age"] = .int(age(Keys.first, gap: nil))
        if let c = s.country { body["country"] = .string(c) }
        if let e = event {
            body["event"] = .string(e)
            body["properties"] = .object(properties ?? [:])
        }
        if let w = want {
            body["show"] = .string(w.0)
            if w.1 { body["force"] = .bool(true) }
        }
        let explicit = want != nil
        send("surveys/eligible", body) { [weak self] result in
            guard case .ok(let j) = result else { return }
            self?.eligible(j, explicit: explicit)
        }
    }

    private func eligible(_ j: [String: RetainwiseValue], explicit: Bool) {
        if let dbg = j["debug"] { log.log("eligible", "\(dbg)") }
        var survey: Survey?
        if let o = j["survey"], !o.isNull {
            do {
                survey = try JSONDecoder().decode(Survey.self, from: JSONEncoder().encode(o))
            } catch {
                log.log("could not read the survey", "\(error)")
            }
        }
        let recheckIn = j["recheck_in"]?.numberValue ?? 0
        let token: Int? = state.with { s in
            // A survey waiting for its delay: ask again when it's due.
            s.recheck?.cancel()
            s.recheck = nil
            if survey == nil && recheckIn > 0 && recheckIn <= 3600 {
                s.recheck = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64((recheckIn * 1000 + 250) * 1_000_000))
                    if Task.isCancelled { return }
                    self?.run { [weak self] in self?.check() }
                }
            }
            guard survey != nil, s.current == nil, explicit || s.options.autoShow else { return nil }
            s.token += 1
            s.current = .pending(s.token)
            return s.token
        }
        guard let tok = token, let sv = survey else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(sv.delayMs)) { [weak self] in
            self?.present(sv, token: tok, attempt: 0)
        }
    }

    /// Main thread. The app may not be ready to show anything yet (launching, another screen being presented): the
    /// presenter then says no and it is tried again a few times, a second apart.
    private func present(_ survey: Survey, token: Int, attempt: Int) {
        let s = state.get()
        guard case .pending(let t)? = s.current, t == token else { return }
        guard let p = s.presenter else {
            log.warn("a survey is due but nothing can show it: add the Retainwise library (not only RetainwiseCore)")
            state.with { $0.current = nil }
            return
        }
        let session = SurveySession(survey: survey, client: self, traits: s.traits, mediaBaseURL: s.host + "/media/", preview: false)
        if case .close = session.firstStep() {
            state.with { $0.current = nil }
            return
        }
        state.with { $0.current = .showing(session) }
        guard p.present(session) else {
            let retry: Bool = state.with { st in
                guard case .showing(let x)? = st.current, x === session else { return false }
                st.current = attempt < 3 ? .pending(token) : nil
                return attempt < 3
            }
            log.log(retry ? "could not show the survey yet: trying again" : "could not show the survey")
            if retry {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.present(survey, token: token, attempt: attempt + 1) }
            }
            return
        }
        session.start()
        emit(.shown(surveyId: survey.id))
    }

    private func closeCurrent(finished: Bool) {
        let cur: Current? = state.with { s in
            let c = s.current
            s.current = nil
            return c
        }
        if case .showing(let session)? = cur { end(session, finished: finished, dismissUI: true) }
    }

    /// The one way a survey ends: dismiss call (closed unfinished), `closed` event, UI taken down.
    func end(_ session: SurveySession, finished: Bool, dismissUI: Bool) {
        let presenter: SurveyPresenting? = state.with { s in
            if case .showing(let x)? = s.current, x === session { s.current = nil }
            return s.presenter
        }
        guard session.markClosed() else { return }
        if !finished && !session.isDone && !session.isPreview {
            send("displays/dismiss", ["id": .string(session.displayId)])
        }
        if !session.isPreview { emit(.closed(surveyId: session.survey.id, completed: session.isDone)) }
        if dismissUI, let p = presenter {
            if Thread.isMainThread { p.dismiss(session) } else { DispatchQueue.main.async { p.dismiss(session) } }
        }
    }

    func emit(_ event: RetainwiseEvent) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let s = self.state.get()
            if let d = s.delegate {
                switch event {
                case .shown(let id): d.retainwiseDidShowSurvey(id)
                case .answered(let id, let r): d.retainwiseDidSaveAnswer(surveyId: id, responseId: r)
                case .completed(let id, let r): d.retainwiseDidCompleteSurvey(surveyId: id, responseId: r)
                case .thanks(let id): d.retainwiseDidShowThanks(surveyId: id)
                case .closed(let id, let c): d.retainwiseDidCloseSurvey(surveyId: id, completed: c)
                }
            }
            for (_, h) in s.handlers where h.0 == nil || h.0 == event.kind { h.1(event) }
        }
    }

    /// https only, except plain http to this computer for local development.
    static func normalizeHost(_ raw: String) -> String? {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while h.hasSuffix("/") { h.removeLast() }
        guard let u = URL(string: h), let scheme = u.scheme?.lowercased(), let host = u.host?.lowercased(), u.path.isEmpty || u.path == "/" else { return nil }
        if scheme == "https" { return h }
        if scheme == "http" && ["localhost", "127.0.0.1", "::1", "10.0.2.2"].contains(host) { return h }
        return nil
    }
}

private final class WeakClient: @unchecked Sendable {
    weak var client: RetainwiseClient?
}
