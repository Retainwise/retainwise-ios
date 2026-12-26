import Foundation

/// A voice note the person sent with an answer: the recording, and its waveform for the player in retainwise.
/// Give it to `SurveySession.answer(_:_:voice:)`; the SDK then owns the file and deletes it when it is done with it.
public struct VoiceClip: Sendable, Equatable {
    /// An .m4a file (AAC), at most 990 KB. 2 minutes at 32 kbps is about 0.5 MB.
    public let file: URL
    /// Up to 64 numbers from 0 to 100.
    public let peaks: [Int]

    public init(file: URL, peaks: [Int] = []) {
        self.file = file
        self.peaks = peaks.prefix(64).map { max(0, min(100, $0)) }
    }
}

/// Sends the recordings of voice notes: POST /api/v1/responses/voice, the same endpoint and rules as the widget
/// (docs/SDK.md, Voice notes). Outside the request queue, so a slow upload never holds up an answer or a check.
///
/// A recording waits for its answer to be saved: the reply carries a token for it. Then it is sent, and tried again
/// after 3, 15 and 60 seconds, then every 5 minutes and whenever the app opens, until the token runs out (an hour).
/// The file is deleted once the server has it, has refused it, or the time is up; the text answer stays either way.
final class VoiceUploads: @unchecked Sendable {
    struct Item: Codable, Equatable {
        let response: String
        let question: String
        /// The file's name in `directory`: an app's folder moves when the app is updated, so never the full path.
        let file: String
        let peaks: [Int]
        let host: String
        let key: String
        let created: Double
        var token: String?
        var tokenAt: Double?
    }

    static let maxBytes = 990_000
    static let timeout: TimeInterval = 60
    /// The server's tokens live an hour.
    static let tokenLife: TimeInterval = 3600
    static let prefix = "retainwise-voice-"

    /// Seconds before each new try; the last one repeats.
    var delays: [TimeInterval] = [3, 15, 60, 300]

    private struct State {
        var api: APIClient?
        var host = ""
        var key = ""
        var items: [Item] = []
        var sending = false
        var failures = 0
        var refused = false
        var timer: Task<Void, Never>?
    }

    private let state = Locked(State())
    private let storage: RetainwiseStorage
    private let directory: URL
    private let log: Logger
    private let now: @Sendable () -> Date

    /// The app's cache folder: private to the app, never in a backup.
    static var defaultDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("com.retainwise.sdk/voice", isDirectory: true)
    }

    init(storage: RetainwiseStorage, directory: URL, log: Logger, now: @escaping @Sendable () -> Date) {
        self.storage = storage
        self.directory = directory
        self.log = log
        self.now = now
        var items: [Item] = []
        if let d = storage.string(Keys.voice)?.data(using: .utf8), let list = try? JSONDecoder().decode([Item].self, from: d) { items = list }
        // From the last launch: a recording whose answer is neither saved nor waiting to be sent never can be (the app
        // was killed at that moment), and one nobody sent (killed while recording or listening) is not ours to keep.
        let waiting = storage.string(Keys.pending) ?? ""
        items.removeAll { $0.token == nil && !waiting.contains($0.response) }
        let keep = Set(items.map(\.file))
        for dir in [directory, FileManager.default.temporaryDirectory] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasPrefix(VoiceUploads.prefix) && !keep.contains(name) {
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
            }
        }
        state.with { $0.items = items }
    }

    /// False once the server has said it takes no recordings: people type instead, until the app starts again.
    var takesVoice: Bool { !state.get().refused }

    /// How many recordings are still on the phone, waiting to be sent.
    var count: Int { state.get().items.count }

    func setup(_ api: APIClient, host: String, key: String) {
        state.with { s in s.api = api; s.host = host; s.key = key }
        start()
    }

    /// The person sent this recording. Call before the answer's save is queued.
    func add(_ clip: VoiceClip, response: String, question: String, host: String, key: String) {
        let name = VoiceUploads.prefix + response + "-" + question + ".m4a"
        let to = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.moveItem(at: clip.file, to: to)
        } catch {
            log.log("voice note: could not keep the recording", "\(error)")
            try? FileManager.default.removeItem(at: clip.file)
            return
        }
        state.with { s in
            s.items.removeAll { $0.file == name }
            s.items.append(Item(response: response, question: question, file: name, peaks: clip.peaks, host: host, key: key, created: now().timeIntervalSince1970))
            persist(s.items)
        }
    }

    /// The server answered a save. Its reply has a token for each recording it takes. A save from an earlier question
    /// says nothing about a later one's recording, so only the questions in this body count.
    func answered(response: String, body: JSONObject, result: APIResult) {
        guard count > 0 else { return }
        let answers = body["answers"]?.objectValue ?? [:]
        var tokens: [String: RetainwiseValue] = [:]
        var saved = false
        if case .ok(let j) = result { saved = true; tokens = j["voice"]?.objectValue ?? [:] }
        var gone: [Item] = []
        state.with { s in
            for i in s.items.indices where s.items[i].response == response && answers[s.items[i].question] != nil {
                if let t = tokens[s.items[i].question]?.stringValue {
                    s.items[i].token = t
                    s.items[i].tokenAt = now().timeIntervalSince1970
                } else {
                    gone.append(s.items[i])
                    if saved { s.refused = true } // the answer is saved, but this server takes no recordings
                }
            }
        }
        for item in gone { drop(item, saved ? "the server takes no recordings" : "its answer was refused") }
        guard saved else { return }
        state.with { persist($0.items) }
        start()
    }

    /// Send what is waiting now, if anything is. Safe to call at any time.
    func start() {
        let go: Bool = state.with { s in
            if s.sending || s.api == nil || s.items.isEmpty { return false }
            s.sending = true
            s.timer?.cancel()
            s.timer = nil
            return true
        }
        if go { Task.detached { [weak self] in await self?.work() } }
    }

    // MARK: internals

    private func work() async {
        while let (api, item) = next() {
            let url = directory.appendingPathComponent(item.file)
            guard let data = try? Data(contentsOf: url), !data.isEmpty, data.count <= VoiceUploads.maxBytes else {
                drop(item, "the file is missing or too big")
                continue
            }
            let query = [("response", item.response), ("question", item.question), ("token", item.token ?? ""),
                         ("peaks", item.peaks.map(String.init).joined(separator: ","))]
            let result = await api.upload(host: item.host, key: item.key, path: "responses/voice", query: query, type: "audio/mp4", body: data)
            if case .ok = result {
                state.with { $0.failures = 0 }
                drop(item, "sent")
                continue
            }
            var status = 0
            if case .failed(let s, _, _, _) = result { status = s }
            if result.isRetryable || status == 429 {
                log.log("voice note: not sent, trying again later", "\(result)")
                retryLater()
                return
            }
            if status == 413 || status == 415 { state.with { $0.refused = true } } // not a recording this server takes
            drop(item, "refused \(result)")
        }
    }

    /// The oldest recording whose answer is saved. Clears `sending` when there is none.
    private func next() -> (APIClient, Item)? {
        let t = now().timeIntervalSince1970
        let old = state.get().items.filter { i in
            i.tokenAt.map { t - $0 > VoiceUploads.tokenLife } ?? (t - i.created > Worker.maxAge) // no token: it goes with its answer, after a week
        }
        for item in old { drop(item, "too old") }
        return state.with { s in
            // Only to the host and key in use now: never to another region's host.
            if let api = s.api, let item = s.items.first(where: { $0.token != nil && $0.host == s.host && $0.key == s.key }) { return (api, item) }
            s.sending = false
            return nil
        }
    }

    private func retryLater() {
        state.with { s in
            let delay = delays[min(s.failures, delays.count - 1)]
            s.failures += 1
            s.sending = false
            s.timer?.cancel()
            s.timer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if !Task.isCancelled { self?.start() }
            }
        }
    }

    private func drop(_ item: Item, _ why: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.file))
        state.with { s in
            s.items.removeAll { $0.file == item.file }
            persist(s.items)
        }
        log.log("voice note:", why, item.response)
    }

    private func persist(_ items: [Item]) {
        if items.isEmpty {
            storage.set(nil, for: Keys.voice)
        } else if let d = try? JSONEncoder().encode(items) {
            storage.set(String(data: d, encoding: .utf8), for: Keys.voice)
        }
    }
}
