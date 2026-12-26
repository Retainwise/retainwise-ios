import Foundation

/// The outcome of one POST to the collect API.
enum APIResult: Sendable {
    case ok([String: RetainwiseValue])
    /// The server answered with an error status. `code`, `field` come from `{"error": {code, message, field}}`.
    case failed(status: Int, code: String?, message: String?, field: String?)
    /// No answer: offline, DNS, TLS, timeout.
    case network(String)

    /// Worth keeping and trying again later: network errors and 5xx. 4xx never.
    var isRetryable: Bool {
        switch self {
        case .network: return true
        case .failed(let s, _, _, _): return s >= 500
        case .ok: return false
        }
    }
}

/// POSTs JSON to `<apiHost>/api/v1/<path>` with the publishable key and the client header.
struct APIClient: Sendable {
    let session: URLSession
    let timeout: TimeInterval

    init(configuration: URLSessionConfiguration? = nil, timeout: TimeInterval) {
        let c = configuration ?? URLSessionConfiguration.ephemeral // no cookies, no cache on disk
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout + 2
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: c)
        self.timeout = timeout
    }

    func post(host: String, key: String, path: String, body: [String: RetainwiseValue]) async -> APIResult {
        guard let url = URL(string: host + "/api/v1/" + path) else { return .network("bad url") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(key, forHTTPHeaderField: "X-Retainwise-Key")
        req.setValue(RetainwiseSDK.clientHeader, forHTTPHeaderField: "X-Retainwise-Client")
        do {
            req.httpBody = try JSONEncoder().encode(body)
        } catch {
            return .failed(status: 400, code: "encode", message: "\(error)", field: nil)
        }
        return await send(req)
    }

    /// POSTs a file as it is (a voice note's recording), with its facts in the query.
    func upload(host: String, key: String, path: String, query: [(String, String)], type: String, body: Data) async -> APIResult {
        var parts = URLComponents(string: host + "/api/v1/" + path)
        parts?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        guard let url = parts?.url else { return .network("bad url") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue(type, forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(key, forHTTPHeaderField: "X-Retainwise-Key")
        req.setValue(RetainwiseSDK.clientHeader, forHTTPHeaderField: "X-Retainwise-Client")
        req.httpBody = body
        return await send(req)
    }

    private func send(_ req: URLRequest) async -> APIResult {
        do {
            let (data, response) = try await session.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONDecoder().decode([String: RetainwiseValue].self, from: data)) ?? [:]
            if (200..<300).contains(status) { return .ok(json) }
            if status == 0 { return .network("no HTTP response") }
            let err = json["error"]?.objectValue
            return .failed(status: status, code: err?["code"]?.stringValue, message: err?["message"]?.stringValue, field: err?["field"]?.stringValue)
        } catch {
            return .network(error.localizedDescription)
        }
    }
}
