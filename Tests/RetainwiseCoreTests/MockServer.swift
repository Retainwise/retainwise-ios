import Foundation
@testable import RetainwiseCore

/// A fake collect API behind URLProtocol. Each test gets its own server, routed by its own publishable key, so tests
/// can run in parallel.
final class MockServer: @unchecked Sendable {
    struct Request {
        let path: String
        let body: [String: RetainwiseValue]
        let headers: [String: String]
        /// What followed the ? (a voice note's facts), and the body as it came.
        var query: [String: String] = [:]
        var data = Data()
    }

    enum Reply {
        case json(Int, [String: RetainwiseValue])
        case offline
    }

    private static let servers = Locked<[String: MockServer]>([:])
    private static let counter = Locked(0)

    let key: String
    private let lock = NSLock()
    private var _requests: [Request] = []
    private var inFlight = 0
    private(set) var maxInFlight = 0
    /// Decides each reply. Default: 200 with `{"ok": true}`, and `{"survey": null}` for eligibility.
    var handler: (Request) -> Reply = { r in
        r.path == "surveys/eligible" ? .json(200, ["survey": .null]) : .json(200, ["ok": true])
    }
    /// Delay before replying, per path.
    var latency: [String: TimeInterval] = [:]

    init() {
        let n = MockServer.counter.with { c -> Int in c += 1; return c }
        key = "pk_test_mock" + String(format: "%012d", n)
        MockServer.servers.with { $0[key] = self }
    }

    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return _requests }
    var paths: [String] { requests.map(\.path) }
    func requests(_ path: String) -> [Request] { requests.filter { $0.path == path } }

    static func server(for key: String?) -> MockServer? { key.flatMap { k in servers.get()[k] } }

    func record(_ r: Request) -> (Reply, TimeInterval) {
        lock.lock()
        _requests.append(r)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        let h = handler
        let l = latency[r.path] ?? 0
        lock.unlock()
        return (h(r), l)
    }

    func finished() { lock.lock(); inFlight -= 1; lock.unlock() }

    func setHandler(_ h: @escaping (Request) -> Reply) { lock.lock(); handler = h; lock.unlock() }

    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [MockURLProtocol.self]
        return c
    }

    /// A client wired to this server, with its own memory storage.
    func client(storage: RetainwiseStorage = MemoryStorage(), languages: [String] = ["en-GB", "fr"], retryBase: TimeInterval = 5,
                now: @escaping @Sendable () -> Date = { Date() }, voiceDirectory: URL? = nil) -> RetainwiseClient {
        let c = RetainwiseClient(storage: storage, urlSessionConfiguration: MockServer.configuration(), retryBase: retryBase,
                                 now: now, languages: { languages }, voiceDirectory: voiceDirectory)
        c.device = DeviceInfo(appVersion: "2.3.1", osVersion: "17.4", device: "phone")
        return c
    }
}

final class MockURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "X-Retainwise-Key")
        guard let server = MockServer.server(for: key), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let path = url.path.replacingOccurrences(of: "/api/v1/", with: "")
        let data = request.httpBody ?? MockURLProtocol.read(request.httpBodyStream)
        let body = (try? JSONDecoder().decode([String: RetainwiseValue].self, from: data)) ?? [:]
        let (reply, latency) = server.record(.init(path: path, body: body, headers: request.allHTTPHeaderFields ?? [:],
                                                    query: MockURLProtocol.query(url), data: data))
        let respond = { [weak self] in
            guard let self = self else { return }
            defer { server.finished() }
            switch reply {
            case .offline:
                self.client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            case .json(let status, let json):
                let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                self.client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: (try? JSONEncoder().encode(json)) ?? Data())
                self.client?.urlProtocolDidFinishLoading(self)
            }
        }
        if latency > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + latency, execute: respond)
        } else {
            respond()
        }
    }

    override func stopLoading() {}

    static func query(_ url: URL) -> [String: String] {
        var out: [String: String] = [:]
        for i in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { out[i.name] = i.value }
        return out
    }

    static func read(_ stream: InputStream?) -> Data {
        guard let s = stream else { return Data() }
        s.open()
        defer { s.close() }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
        }
        return data
    }
}

/// Records what the client asks the UI to do.
final class FakePresenter: SurveyPresenting, @unchecked Sendable {
    private let lock = NSLock()
    private var _shown: [SurveySession] = []
    private var _dismissed = 0
    var accept = true

    var shown: [SurveySession] { lock.lock(); defer { lock.unlock() }; return _shown }
    var dismissed: Int { lock.lock(); defer { lock.unlock() }; return _dismissed }

    func present(_ session: SurveySession) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard accept else { return false }
        _shown.append(session)
        return true
    }

    func dismiss(_ session: SurveySession) { lock.lock(); _dismissed += 1; lock.unlock() }
}

/// Collects events.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [RetainwiseEvent] = []
    var events: [RetainwiseEvent] { lock.lock(); defer { lock.unlock() }; return _events }
    func add(_ e: RetainwiseEvent) { lock.lock(); _events.append(e); lock.unlock() }
}

enum Fixture {
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    /// The `survey` object of an eligibility answer.
    static func survey(_ name: String) throws -> Survey {
        let all = try JSONDecoder().decode([String: RetainwiseValue].self, from: data(name))
        return try JSONDecoder().decode(Survey.self, from: JSONEncoder().encode(all["survey"]!))
    }

    static func eligible(_ name: String) throws -> [String: RetainwiseValue] {
        try JSONDecoder().decode([String: RetainwiseValue].self, from: data(name))
    }

    static var names: [String] {
        let dir = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }
}

/// Polls until `f` is true or the time is up.
func eventually(_ seconds: Double = 3, _ f: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if f() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return f()
}
