import Foundation

/// One network call, stamped with who is asking when it was made.
struct Job: Sendable {
    enum Kind: Sendable, Equatable {
        case plain
        /// Answers: kept and retried while offline (network errors and 5xx). Keyed by the response id.
        case response(id: String)
    }

    enum Action: Sendable {
        case post(path: String, body: JSONObject, kind: Kind, completion: (@Sendable (APIResult) -> Void)?)
        /// Use this API client, host and key from now on (configure).
        case setup(APIClient, host: String, key: String)
        /// Send the answers kept from earlier. `force` ignores the backoff (launch, network back).
        case flush(force: Bool)
        /// For tests: resumes once everything queued before it has run.
        case barrier(@Sendable () -> Void)
    }

    let action: Action
}

/// Answers that could not be sent yet, kept in memory and in app storage.
struct PendingResponse: Codable, Equatable, Sendable {
    let id: String
    var body: JSONObject
    let host: String
    let key: String
    var attempts: Int
    var nextAttempt: Double
    let created: Double
}

/// All network calls run here one after another (the widget's single promise chain), so identify reaches the server
/// before the next eligibility check and answers arrive in order. Enqueueing is synchronous and keeps call order.
final class RequestQueue: @unchecked Sendable {
    private var continuation: AsyncStream<Job>.Continuation!
    private let worker: Worker
    private let timer = Locked<Task<Void, Never>?>(nil)

    init(storage: RetainwiseStorage, log: Logger, now: @escaping @Sendable () -> Date, retryBase: TimeInterval,
         onAnswer: @escaping @Sendable (String, JSONObject, APIResult) -> Void = { _, _, _ in },
         onWrongRegion: @escaping @Sendable (String) -> Void) {
        var cont: AsyncStream<Job>.Continuation!
        let stream = AsyncStream<Job>(bufferingPolicy: .unbounded) { cont = $0 }
        let box = WeakQueue()
        let w = Worker(storage: storage, log: log, now: now, retryBase: retryBase, onAnswer: onAnswer, onWrongRegion: onWrongRegion,
                       scheduler: { delay in box.queue?.flushLater(after: delay) })
        worker = w
        continuation = cont
        box.queue = self
        Task.detached {
            for await job in stream { await w.run(job) }
        }
    }

    deinit { continuation.finish() }

    func enqueue(_ action: Job.Action) { continuation.yield(Job(action: action)) }

    /// Waits until every job queued before this call has finished.
    func drain() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            enqueue(.barrier { c.resume() })
        }
    }

    func pendingCount() async -> Int { await worker.pendingCount() }

    /// One timer for the next retry; a newer schedule replaces it.
    private func flushLater(after delay: TimeInterval) {
        let t = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.05, delay) * 1_000_000_000))
            if Task.isCancelled { return }
            self?.enqueue(.flush(force: false))
        }
        timer.with { old in old?.cancel(); old = t }
    }
}

private final class WeakQueue: @unchecked Sendable {
    weak var queue: RequestQueue?
}

actor Worker {
    private let storage: RetainwiseStorage
    private let log: Logger
    private let now: @Sendable () -> Date
    private let retryBase: TimeInterval
    /// A save the server took or refused for good (response id, what was sent, the outcome): not one kept for later.
    private let onAnswer: @Sendable (String, JSONObject, APIResult) -> Void
    private let onWrongRegion: @Sendable (String) -> Void
    private var api: APIClient?
    private var host = ""
    private var key = ""
    private var off = false
    private var pending: [PendingResponse]
    private let scheduler: @Sendable (TimeInterval) -> Void

    static let maxPending = 50
    static let maxAge: TimeInterval = 7 * 24 * 3600
    static let maxAttempts = 20

    init(storage: RetainwiseStorage, log: Logger, now: @escaping @Sendable () -> Date, retryBase: TimeInterval,
         onAnswer: @escaping @Sendable (String, JSONObject, APIResult) -> Void = { _, _, _ in },
         onWrongRegion: @escaping @Sendable (String) -> Void, scheduler: @escaping @Sendable (TimeInterval) -> Void) {
        self.scheduler = scheduler
        self.storage = storage
        self.log = log
        self.now = now
        self.retryBase = retryBase
        self.onAnswer = onAnswer
        self.onWrongRegion = onWrongRegion
        if let s = storage.string(Keys.pending), let d = s.data(using: .utf8),
           let list = try? JSONDecoder().decode([PendingResponse].self, from: d) {
            pending = list
        } else {
            pending = []
        }
    }

    func pendingCount() -> Int { pending.count }

    func run(_ job: Job) async {
        switch job.action {
        case .setup(let a, let h, let k):
            api = a; host = h; key = k
        case .barrier(let f):
            f()
        case .flush(let force):
            await flush(force: force)
        case .post(let path, let body, let kind, let completion):
            guard let api = api, !off else {
                completion?(.network("not configured"))
                return
            }
            var result = await api.post(host: host, key: key, path: path, body: body)
            var sent = body
            if case .response = kind, Worker.isUnknownDisplay(result), sent["display_id"] != nil {
                // The display was never recorded (it failed offline): the answers still count without it.
                sent["display_id"] = nil
                result = await api.post(host: host, key: key, path: path, body: sent)
            }
            handleRegion(result)
            if case .response(let id) = kind {
                switch result {
                case .ok:
                    remove(id)
                    onAnswer(id, sent, result)
                case _ where result.isRetryable:
                    keep(id: id, body: sent)
                    log.log("offline: kept answers", id, "to retry")
                default:
                    remove(id) // 4xx: never retried
                    onAnswer(id, sent, result)
                }
            }
            if case .ok = result { log.log(path, "ok") } else { log.log(path, "failed", "\(result)") }
            completion?(result)
            if case .ok = result, !pending.isEmpty { await flush(force: true) } // the network is back
        }
    }

    private func handleRegion(_ r: APIResult) {
        if case .failed(421, "wrong_region", let msg, _) = r {
            off = true
            onWrongRegion(msg ?? "This key belongs to another data region: check apiHost.")
        }
    }

    static func isUnknownDisplay(_ r: APIResult) -> Bool {
        if case .failed(422, _, _, "display_id") = r { return true }
        return false
    }

    // MARK: offline answers

    private func keep(id: String, body: JSONObject) {
        let t = now().timeIntervalSince1970
        if let i = pending.firstIndex(where: { $0.id == id }) {
            // The newest save carries the whole answer set: it replaces the older one.
            pending[i].body = body
            pending[i].attempts += 1
            pending[i].nextAttempt = t + backoff(pending[i].attempts)
        } else {
            pending.append(PendingResponse(id: id, body: body, host: host, key: key, attempts: 1, nextAttempt: t + backoff(1), created: t))
            if pending.count > Worker.maxPending { pending.removeFirst(pending.count - Worker.maxPending) }
        }
        persist()
        schedule()
    }

    private func remove(_ id: String) {
        guard pending.contains(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        persist()
    }

    /// 5 s, 10 s, 20 s … up to 10 minutes.
    func backoff(_ attempts: Int) -> TimeInterval {
        min(600, retryBase * pow(2, Double(max(0, attempts - 1))))
    }

    private func flush(force: Bool) async {
        guard let api = api, !off else { return }
        let t = now().timeIntervalSince1970
        let before = pending.count
        pending.removeAll { t - $0.created > Worker.maxAge || $0.attempts > Worker.maxAttempts }
        if pending.count != before { persist() }
        for entry in pending {
            // Only to the host and key in use now: never to another region's host.
            guard entry.host == host, entry.key == key, force || entry.nextAttempt <= t else { continue }
            var body = entry.body
            var result = await api.post(host: host, key: key, path: "responses", body: body)
            if Worker.isUnknownDisplay(result), body["display_id"] != nil {
                body["display_id"] = nil
                result = await api.post(host: host, key: key, path: "responses", body: body)
            }
            handleRegion(result)
            switch result {
            case .ok:
                log.log("sent kept answers", entry.id)
                remove(entry.id)
                onAnswer(entry.id, body, result)
            case _ where result.isRetryable:
                if let i = pending.firstIndex(where: { $0.id == entry.id }) {
                    pending[i].attempts += 1
                    pending[i].nextAttempt = now().timeIntervalSince1970 + backoff(pending[i].attempts)
                }
                persist()
                schedule()
                return // still offline: try the rest later
            default:
                log.log("dropped kept answers", entry.id, "\(result)")
                remove(entry.id)
                onAnswer(entry.id, body, result)
            }
        }
        schedule()
    }

    private func schedule() {
        guard let next = pending.filter({ $0.host == host && $0.key == key }).map(\.nextAttempt).min(), !host.isEmpty else { return }
        scheduler(max(0, next - now().timeIntervalSince1970))
    }

    private func persist() {
        if pending.isEmpty {
            storage.set(nil, for: Keys.pending)
        } else if let d = try? JSONEncoder().encode(pending) {
            storage.set(String(data: d, encoding: .utf8), for: Keys.pending)
        }
    }
}
