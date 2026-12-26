import Foundation
import Testing
@testable import RetainwiseCore

/// Real payloads: written by Scripts/make_fixtures.php with the server's own Survey::publicPayload.
@Suite struct DecodingTests {
    @Test func everyFixtureDecodes() throws {
        let names = Fixture.names
        #expect(names.count >= 13)
        for n in names {
            let s = try Fixture.survey(n)
            #expect(!s.questions.isEmpty, "\(n)")
            #expect(s.questions.contains { $0.type.isEnding }, "\(n) has an ending")
        }
    }

    @Test func everyQuestionTypeIsCovered() throws {
        var seen = Set<String>()
        for n in Fixture.names { for q in try Fixture.survey(n).questions { seen.insert(q.type.raw) } }
        let all = ["nps", "rating", "stars", "ces", "single", "multi", "yesno", "text", "contact", "message", "button", "thanks", "redirect"]
        for t in all { #expect(seen.contains(t), "fixtures include \(t)") }
        for n in Fixture.names {
            for q in try Fixture.survey(n).questions {
                if case .other(let raw) = q.type { Issue.record("unknown type \(raw) in \(n)") }
            }
        }
    }

    @Test func kitchenSinkFields() throws {
        let s = try Fixture.survey("kitchen_sink")
        #expect(s.id == "11111111-2222-4333-8444-555555555555")
        #expect(s.version == 3)
        #expect(s.locale == "en")
        #expect(s.delayMs == 1500)
        #expect(s.org == "Tidewell")
        #expect(s.ui.isEmpty)
        let q = Dictionary(uniqueKeysWithValues: s.questions.map { ($0.id, $0) })

        #expect(q["score"]?.type == .nps)
        #expect(q["score"]?.labels?["low"] == "Not likely")
        #expect(q["score"]?.required == true)
        #expect(q["score"]?.range == 0...10)
        #expect(q["score"]?.logic == [Rule(op: "lte", value: 6, goto: "why_low")])

        #expect(q["love"]?.options.map(\.id) == ["speed", "price", "support"])
        #expect(q["love"]?.required == true)

        #expect(q["review"]?.type == .button)
        #expect(q["review"]?.promotersOnly == true)
        #expect(q["review"]?.label == "Write a review")
        #expect(q["review"]?.safeURL == "https://example.com/review")
        #expect(q["review"]?.required == false)

        #expect(q["why_low"]?.voice == true)
        #expect(q["why_low"]?.placeholder == "A sentence or two")
        #expect(q["why_low"]?.showIf == Condition(matchAny: false, rules: [Rule(q: "score", op: "lte", value: 6)]))

        #expect(q["ease"]?.scale == 7)
        #expect(q["ease"]?.range == 1...7)
        #expect(q["stars"]?.range == 1...5)
        #expect(q["stars"]?.body == "Five stars means you would miss it.")
        #expect(q["effort"]?.labels == ["low": "Strongly disagree", "high": "Strongly agree"]) // the server's CES default
        #expect(q["effort"]?.range == 1...7)

        #expect(q["plan"]?.hideIf == Condition(matchAny: true, rules: [Rule(q: "love", op: "in", value: ["price"])]))
        #expect(q["again"]?.labels == ["yes": "Sure", "no": "Nope"])
        #expect(q["again"]?.logic.first?.goto == "end")

        #expect(q["reach"]?.fields == ["name", "email", "phone"])
        #expect(q["reach"]?.privacy == "We only use this to reply.")
        #expect(q["reach"]?.required == false)

        #expect(q["note"]?.type == .message)
        #expect(q["note"]?.image == "0f8fad5b-d9cb-469f-a165-70867728950e")
        #expect(q["note"]?.label == "Got it")

        #expect(q["thanks"]?.type == .thanks)
        #expect(q["away"]?.type == .redirect)
        #expect(q["away"]?.safeURL == "https://example.com/help")

        #expect(s.look.isModal)
        #expect(s.look.color == "#F5C518")
        #expect(s.look.onColorIsDark) // dark text on yellow
        #expect(s.look.radius == 16)
        #expect(s.look.theme == "dark")
        #expect(s.look.font == "rounded")
        #expect(s.look.logo == "7c9e6679-7425-40de-944b-e07fc1f90ae7")
        #expect(s.look.badge == "https://retainwise.io/?ref=badge")
        #expect(s.look.showsBadge)
    }

    @Test func translatedPayload() throws {
        let s = try Fixture.survey("kitchen_sink_fr")
        #expect(s.locale == "fr")
        #expect(s.ui == ["next": "Continuer"])
        #expect(s.questions[0].text.hasPrefix("Bonjour"))
        #expect(s.questions[1].options.map(\.label) == ["Rapidité", "Prix", "Support"])
        let t = Strings.resolve(locale: s.locale, overrides: s.ui)
        #expect(t["next"] == "Continuer")
        #expect(t["submit"] == "Envoyer")
        #expect(t["vRecord"] == "Enregistrer un message vocal")
    }

    @Test func templateDefaults() throws {
        let nps = try Fixture.survey("template_nps")
        #expect(nps.look.position == "bottom-right")
        #expect(!nps.look.isModal)
        #expect(nps.look.color == "#2846EB")
        #expect(!nps.look.onColorIsDark)
        #expect(nps.delayMs == 5000)
        #expect(nps.questions[1].voice)
        #expect(nps.questions[1].required == false) // open questions are optional unless marked
        let csat = try Fixture.survey("template_csat")
        #expect(csat.questions[0].scale == 5)
        #expect(csat.questions[2].showIf?.matchAny == true)
    }

    @Test func privacyNotice() throws {
        func look(_ privacy: String) throws -> Look {
            try Survey.decode(Data(#"{"id":"x","version":1,"questions":[{"id":"a","type":"text","text":"Why?"}],"appearance":{"radius":8\#(privacy)}}"#.utf8)).look
        }
        let n = try look(#","privacy":{"url":"https://tidewell.io/privacy","text":" We use your answers to improve our coffee. "}"#).privacy
        #expect(n?.url == "https://tidewell.io/privacy")
        #expect(n?.text == "We use your answers to improve our coffee.")
        #expect(try look(#","privacy":{"url":"https://tidewell.io/privacy"}"#).privacy?.text == "")
        #expect(try look("").privacy == nil)
        for bad in ["http://tidewell.io", "javascript:alert(1)", "https://a b", ""] {
            #expect(try look(#","privacy":{"url":"\#(bad)","text":"x"}"#).privacy == nil, "\(bad)")
        }
        #expect(try look(#","privacy":"https://tidewell.io""#).privacy == nil)
        #expect(["en", "fr", "de", "es", "hi"].map { Strings.resolve(locale: $0)["privacy"] ?? "" }
            == ["Privacy notice", "Avis de confidentialité", "Datenschutzhinweis", "Aviso de privacidad", "Privacy notice"])
    }

    @Test func lenientDecoding() throws {
        let json = """
        {"id":"x","version":2,"questions":[{"id":"a","type":"slider","text":"New?"},{"id":"b","type":"rating","text":"R","scale":40}],
         "appearance":{"color":"red","radius":"30","theme":"neon","font":"comic","logo":"../x","badge":"http://x"},"ui":[],"delay_ms":999999}
        """
        let s = try Survey.decode(Data(json.utf8))
        #expect(s.questions[0].type == .other("slider"))
        #expect(s.questions[0].required == false)
        #expect(s.questions[1].scale == 10)
        #expect(s.look.color == "#2846EB")
        #expect(s.look.radius == 24)
        #expect(s.look.theme == "light")
        #expect(s.look.font == nil)
        #expect(s.look.logo == nil)
        #expect(s.look.badge == nil)
        #expect(s.ui.isEmpty)
        #expect(s.delayMs == 60000)
        #expect(s.locale == "en")
    }

    @Test func unsafeLinksAreRefused() throws {
        for (u, ok) in [("https://a.com/x", true), ("/pricing", true), ("//evil.com", false), ("javascript:alert(1)", false), ("https://a.com/<x>", false)] {
            let json = #"{"id":"b","type":"button","text":"t","label":"Go","url":"\#(u)"}"#
            let q = try JSONDecoder().decode(Question.self, from: Data(json.utf8))
            #expect((q.safeURL != nil) == ok, "\(u)")
        }
    }

    @Test func valuesKeepTheirKind() throws {
        let json = #"{"a":true,"b":1,"c":1.5,"d":"x","e":null,"f":[1,"y"],"g":{"h":false}}"#
        let v = try JSONDecoder().decode([String: RetainwiseValue].self, from: Data(json.utf8))
        #expect(v["a"] == .bool(true))
        #expect(v["b"] == .int(1))
        #expect(v["c"] == .double(1.5))
        #expect(v["d"] == .string("x"))
        #expect(v["e"] == .null)
        #expect(v["f"] == .array([.int(1), .string("y")]))
        #expect(v["g"] == .object(["h": .bool(false)]))
        let back = try JSONDecoder().decode([String: RetainwiseValue].self, from: JSONEncoder().encode(v))
        #expect(back == v)
        // Answers must reach the server as whole numbers.
        let enc = String(data: try JSONEncoder().encode(RetainwiseValue.int(9)), encoding: .utf8)
        #expect(enc == "9")
    }

    @Test func valuesFromAny() {
        let d = Date(timeIntervalSince1970: 0)
        #expect(RetainwiseValue(any: "x") == .string("x"))
        #expect(RetainwiseValue(any: 3) == .int(3))
        #expect(RetainwiseValue(any: true) == .bool(true))
        #expect(RetainwiseValue(any: 2.5) == .double(2.5))
        #expect(RetainwiseValue(any: d) == .string("1970-01-01T00:00:00.000Z"))
        #expect(RetainwiseValue(any: NSObject()) == nil)
        let flat = RetainwiseValue.flat(["a": .string(String(repeating: "x", count: 600)), "b": .array([1]), "c": .object([:]), "d": 1])
        #expect(flat["a"]?.stringValue?.count == 500)
        #expect(flat["b"] == nil)
        #expect(flat["c"] == nil)
        #expect(flat["d"] == .int(1))
    }
}
