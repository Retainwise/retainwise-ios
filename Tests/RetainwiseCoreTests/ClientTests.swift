import Foundation
import Testing
@testable import RetainwiseCore

@Suite struct ClientTests {
    let host = "https://api.example.test"

    @Test func headersAndIds() async throws {
        let server = MockServer()
        let storage = MemoryStorage()
        let c = server.client(storage: storage)
        c.configure(key: server.key, apiHost: host + "/")
        c.identify(userId: "u_42")
        await c.waitForPendingRequests()
        #expect(await eventually { server.requests("surveys/eligible").count == 1 })

        let r = server.requests[0]
        #expect(r.path == "identify")
        #expect(r.headers["X-Retainwise-Key"] == server.key)
        #expect(r.headers["X-Retainwise-Client"] == "ios/0.1.0")
        #expect(r.headers["Content-Type"] == "application/json")
        let anon = try #require(r.body["anonymous_id"]?.stringValue)
        #expect(anon.range(of: "^a_[0-9a-f]{32}$", options: .regularExpression) != nil)
        #expect(storage.string("retainwise_anon") == anon)
        #expect(storage.string("retainwise_user") == "u_42")
        #expect(c.anonymousId == anon)

        // The ids survive a restart.
        let server2 = MockServer()
        let c2 = server2.client(storage: storage)
        c2.configure(key: server2.key, apiHost: host)
        #expect(await eventually { server2.requests("surveys/eligible").count == 1 })
        let e = server2.requests("surveys/eligible")[0].body
        #expect(e["anonymous_id"]?.stringValue == anon)
        #expect(e["user_id"]?.stringValue == "u_42")
    }

    @Test func callsBeforeConfigureAreReplayedInOrder() async throws {
        let server = MockServer()
        let c = server.client()
        c.identify(userId: "early", traits: ["email": "ada@example.com", "name": "Ada", "plan": "pro", "nested": ["x": 1]])
        c.group(id: "acc_1", traits: ["name": "Orbitly", "seats": 5])
        c.track("signed_up", properties: ["source": "ad"])
        #expect(server.requests.isEmpty)
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { server.requests("surveys/eligible").count == 2 })
        await c.waitForPendingRequests()
        // identify, group, track, its eligibility check, then the launch check.
        #expect(server.paths == ["identify", "group", "track", "surveys/eligible", "surveys/eligible"])
        let id = server.requests[0].body
        #expect(id["user_id"]?.stringValue == "early")
        #expect(id["email"]?.stringValue == "ada@example.com")
        #expect(id["name"]?.stringValue == "Ada")
        #expect(id["attributes"] == .object(["plan": "pro"])) // nested values never travel
        let g = server.requests[1].body
        #expect(g["account_id"]?.stringValue == "acc_1")
        #expect(g["traits"] == .object(["name": "Orbitly", "seats": 5]))
        let t = server.requests[2].body
        #expect(t["event"]?.stringValue == "signed_up")
        #expect(t["url"] == nil)
        let check = server.requests[3].body
        #expect(check["event"]?.stringValue == "signed_up")
        #expect(check["properties"] == .object(["source": "ad"]))
        #expect(check["user_id"]?.stringValue == "early")
    }

    @Test func identifyReachesTheServerBeforeTheNextEligibilityCheck() async throws {
        let server = MockServer()
        server.latency = ["identify": 0.3] // a slow identify must still come first
        let c = server.client()
        c.configure(key: server.key, apiHost: host)
        c.identify(userId: "u_1", userHash: String(repeating: "ab", count: 32))
        c.screen("Settings")
        #expect(await eventually { server.requests("surveys/eligible").count == 2 })
        await c.waitForPendingRequests()
        #expect(server.paths == ["identify", "surveys/eligible", "surveys/eligible"])
        #expect(server.maxInFlight == 1) // one request at a time
        for r in server.requests {
            #expect(r.body["user_id"]?.stringValue == "u_1")
            #expect(r.body["user_hash"]?.stringValue == String(repeating: "ab", count: 32))
        }
        #expect(server.requests[2].body["screen"]?.stringValue == "Settings")
    }

    @Test func mobileEligibilityFields() async throws {
        let server = MockServer()
        let c = server.client(languages: ["de-AT", "en-US", "x!"])
        c.configure(key: server.key, apiHost: host)
        c.screen("  Checkout  ")
        #expect(await eventually { server.requests("surveys/eligible").count == 2 })
        let b = server.requests("surveys/eligible")[1].body
        #expect(b["platform"]?.stringValue == "ios")
        #expect(b["screen"]?.stringValue == "Checkout")
        #expect(b["app_version"]?.stringValue == "2.3.1")
        #expect(b["os_version"]?.stringValue == "17.4")
        #expect(b["device"]?.stringValue == "phone")
        #expect(b["locale"]?.stringValue == "de-AT")
        #expect(b["languages"] == .array(["de-AT", "en-US"]))
        #expect(b["url"] == nil) // mobile sends screen, never url
        #expect(b["session_age"]?.intValue != nil)
        #expect(b["first_seen_age"]?.intValue != nil)
        #expect(b["user_id"] == nil)
        #expect(b["show"] == nil)

        c.set(language: "fr", country: "de")
        c.show(survey: "nps", force: true)
        #expect(await eventually { server.requests("surveys/eligible").count == 3 })
        let s = server.requests("surveys/eligible")[2].body
        #expect(s["locale"]?.stringValue == "fr")
        #expect(s["languages"] == .array(["fr"]))
        #expect(s["country"]?.stringValue == "DE")
        #expect(s["show"]?.stringValue == "nps")
        #expect(s["force"] == .bool(true))

        c.set(country: "") // clears the country, keeps the language
        c.screen("Home")
        #expect(await eventually { server.requests("surveys/eligible").count == 4 })
        let h = server.requests("surveys/eligible")[3].body
        #expect(h["country"] == nil)
        #expect(h["locale"]?.stringValue == "fr")
    }

    @Test func everyCallCarriesTheAppFacts() async throws {
        let server = MockServer()
        let c = server.client()
        c.track("before_any_screen")
        c.configure(key: server.key, apiHost: host)
        c.screen("Billing")
        c.identify(userId: "u_5")
        c.group(id: "acc_5")
        c.track("upgraded")
        #expect(await eventually { server.requests("surveys/eligible").count == 4 })
        await c.waitForPendingRequests()
        for r in server.requests {
            #expect(r.body["platform"]?.stringValue == "ios", "\(r.path)")
            #expect(r.body["app_version"]?.stringValue == "2.3.1", "\(r.path)")
            #expect(r.body["os_version"]?.stringValue == "17.4", "\(r.path)")
            #expect(r.body["device"]?.stringValue == "phone", "\(r.path)")
            #expect(r.body["url"] == nil, "\(r.path)")
        }
        // The screen is the one current when each call was made; never blank.
        #expect(server.requests("track")[0].body["screen"] == nil)
        #expect(server.requests("identify")[0].body["screen"]?.stringValue == "Billing")
        #expect(server.requests("group")[0].body["screen"]?.stringValue == "Billing")
        #expect(server.requests("track")[1].body["screen"]?.stringValue == "Billing")
    }

    @Test func whoIsAskingIsStampedWhenTheCallIsMade() async throws {
        let server = MockServer()
        server.latency = ["surveys/eligible": 0.2]
        let c = server.client()
        c.configure(key: server.key, apiHost: host)
        c.identify(userId: "first")
        c.track("clicked")
        c.reset()
        c.track("after_reset")
        #expect(await eventually(4) { server.requests("track").count == 2 && server.requests("surveys/eligible").count >= 3 })
        let tracks = server.requests("track")
        #expect(tracks[0].body["user_id"]?.stringValue == "first")
        #expect(tracks[1].body["user_id"] == nil)
        #expect(tracks[0].body["anonymous_id"] != tracks[1].body["anonymous_id"])
        #expect(c.userId == nil)
    }

    @Test func resetForgetsTheUser() async throws {
        let server = MockServer()
        let storage = MemoryStorage()
        let c = server.client(storage: storage)
        c.configure(key: server.key, apiHost: host)
        c.identify(userId: "u_9", userHash: "not-a-hash")
        await c.waitForPendingRequests()
        #expect(storage.string("retainwise_user_hash") == nil) // a malformed hash is never sent
        let before = c.anonymousId
        c.reset()
        #expect(c.anonymousId != before)
        #expect(storage.string("retainwise_user") == nil)
        #expect(storage.string("retainwise_anon") == c.anonymousId)
        #expect(storage.string("retainwise_first") == nil)
    }

    @Test func badKeysAndHostsAreRefused() async {
        let server = MockServer()
        let c = server.client()
        c.configure(key: "sk_live_secret", apiHost: host)
        #expect(!c.isConfigured)
        c.configure(key: server.key, apiHost: "http://api.example.test")
        #expect(!c.isConfigured)
        #expect(RetainwiseClient.normalizeHost("http://127.0.0.1:8341/") == "http://127.0.0.1:8341")
        #expect(RetainwiseClient.normalizeHost("https://api.eu.retainwise.io") == "https://api.eu.retainwise.io")
        #expect(RetainwiseClient.normalizeHost("https://api.retainwise.io/v1") == nil)
        #expect(RetainwiseClient.normalizeHost("ftp://x") == nil)
        c.track("bad name!") // ignored: the server would refuse it
        c.configure(key: server.key, apiHost: host)
        #expect(c.isConfigured)
        await c.waitForPendingRequests()
        #expect(await eventually { server.requests("surveys/eligible").count == 1 })
        #expect(server.requests("track").isEmpty)
    }

    @Test func wrongRegionStopsSending() async throws {
        let server = MockServer()
        server.setHandler { _ in .json(421, ["error": ["code": "wrong_region", "message": "This workspace is stored in the EU."]]) }
        let c = server.client()
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually { server.requests.count == 1 })
        await c.waitForPendingRequests()
        c.track("after")
        c.identify(userId: "x")
        await c.waitForPendingRequests()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(server.requests.count == 1)
    }

    @Test func recheckAsksAgainWhenTheDelayIsDue() async throws {
        let server = MockServer()
        let n = Locked(0)
        server.setHandler { r in
            guard r.path == "surveys/eligible" else { return .json(200, ["ok": true]) }
            let k = n.with { v -> Int in v += 1; return v }
            return .json(200, k == 1 ? ["survey": .null, "recheck_in": 1] : ["survey": .null])
        }
        let c = server.client()
        c.configure(key: server.key, apiHost: host)
        #expect(await eventually(4) { server.requests("surveys/eligible").count == 2 })
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(server.requests("surveys/eligible").count == 2) // no recheck_in the second time
    }
}
