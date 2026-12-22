import Foundation
import Testing
@testable import RetainwiseCore

@Suite struct LogicTests {
    typealias V = RetainwiseValue

    @Test func operators() {
        let t = SurveyFlow.test
        #expect(t(Rule(op: "answered"), 3))
        #expect(!t(Rule(op: "answered"), nil))
        #expect(t(Rule(op: "skipped"), nil))
        #expect(t(Rule(op: "eq", value: 9), 9))
        #expect(t(Rule(op: "eq", value: "9"), 9)) // loose ==, like the widget
        #expect(t(Rule(op: "eq", value: "no"), "no"))
        #expect(!t(Rule(op: "eq", value: "no"), nil))
        #expect(t(Rule(op: "eq", value: "speed"), ["price", "speed"])) // multi: contains
        #expect(!t(Rule(op: "eq", value: "x"), ["price", "speed"]))
        #expect(t(Rule(op: "neq", value: "yes"), nil))
        #expect(t(Rule(op: "neq", value: "yes"), "no"))
        #expect(!t(Rule(op: "neq", value: 5), 5))
        #expect(t(Rule(op: "in", value: ["a", "b"]), "b"))
        #expect(t(Rule(op: "in", value: ["a", "b"]), ["c", "a"]))
        #expect(!t(Rule(op: "in", value: ["a", "b"]), nil))
        #expect(!t(Rule(op: "in", value: ["9"]), 9)) // strict, like indexOf
        #expect(t(Rule(op: "in", value: [9, 10]), 9))
        #expect(t(Rule(op: "not_in", value: ["a"]), "b"))
        #expect(t(Rule(op: "not_in", value: ["a"]), nil))
        #expect(!t(Rule(op: "not_in", value: ["a"]), ["a"]))
        #expect(t(Rule(op: "contains", value: "SLOW"), "It is slow to load"))
        #expect(!t(Rule(op: "contains", value: "x"), 5))
        #expect(t(Rule(op: "gt", value: 6), 7))
        #expect(!t(Rule(op: "gt", value: 6), 6))
        #expect(t(Rule(op: "gte", value: 6), 6))
        #expect(t(Rule(op: "lt", value: 6), 5))
        #expect(t(Rule(op: "lte", value: 6), 6))
        #expect(t(Rule(op: "lte", value: 6), 0))
        #expect(!t(Rule(op: "lte", value: 6), nil)) // skipped never compares
        #expect(t(Rule(op: "gte", value: 9.5), 10))
        #expect(!t(Rule(op: "bogus", value: 1), 1))
    }

    @Test func conditions() {
        let all = Condition(matchAny: false, rules: [Rule(q: "a", op: "gte", value: 9), Rule(q: "b", op: "eq", value: "yes")])
        let any = Condition(matchAny: true, rules: all.rules)
        #expect(SurveyFlow.cond(all, ["a": 9, "b": "yes"]))
        #expect(!SurveyFlow.cond(all, ["a": 9, "b": "no"]))
        #expect(SurveyFlow.cond(any, ["a": 9, "b": "no"]))
        #expect(!SurveyFlow.cond(any, ["a": 2]))
        #expect(SurveyFlow.cond(Condition(matchAny: false, rules: []), [:]))
        #expect(!SurveyFlow.cond(Condition(matchAny: true, rules: []), [:]))
    }

    /// The kitchen sink: score → (jump to why_low if ≤ 6) → love → review (promoters) → why_low (≤ 6 only) → ease →
    /// stars → effort → plan (hidden if they love the price) → again (no → end) → reach → note → thanks → away.
    @Test func kitchenSinkPaths() throws {
        let s = try Fixture.survey("kitchen_sink")
        let f = SurveyFlow(questions: s.questions)
        let i = { (id: String) in f.index(of: id)! }
        #expect(f.from(0, [:]) == 0)
        #expect(f.stepCount == 11)

        // A detractor jumps over love and review to why_low.
        #expect(f.next(i("score"), ["score": 3]) == i("why_low"))
        // A promoter goes on to love, then sees the review button.
        #expect(f.next(i("score"), ["score": 10]) == i("love"))
        #expect(f.next(i("love"), ["score": 10, "love": ["speed"]]) == i("review"))
        // A passive (7–8) skips the promoters-only button and the detractor question.
        #expect(f.next(i("love"), ["score": 7, "love": ["speed"]]) == i("ease"))
        // Loving the price hides the plan question.
        #expect(f.next(i("effort"), ["love": ["price"]]) == i("again"))
        #expect(f.next(i("effort"), ["love": ["speed"]]) == i("plan"))
        // "No" jumps to the first shown ending.
        #expect(f.next(i("again"), ["again": "no"]) == i("thanks"))
        #expect(f.isLast(i("again"), ["again": "no"]))
        #expect(f.next(i("again"), ["again": "yes"]) == i("reach"))
        #expect(!f.isLast(i("again"), ["again": "yes"]))
        #expect(f.next(i("note"), [:]) == i("thanks"))
        #expect(f.isLast(i("note"), [:]))
        #expect(f.stepNumber(i("note")) == 11)
        #expect(f.stepNumber(i("score")) == 1)
    }

    @Test func jumpsOnlyGoForward() throws {
        let json = """
        [{"id":"a","type":"nps","text":"A"},
         {"id":"b","type":"yesno","text":"B","logic":[{"op":"eq","value":"yes","goto":"a"},{"op":"eq","value":"yes","goto":"d"}]},
         {"id":"c","type":"text","text":"C"},
         {"id":"d","type":"text","text":"D","logic":[{"q":"a","op":"lte","value":3,"goto":"end"}]},
         {"id":"e","type":"text","text":"E"}]
        """
        let f = SurveyFlow(questions: try JSONDecoder().decode([Question].self, from: Data(json.utf8)))
        #expect(f.next(1, ["b": "yes"]) == 3) // the backward jump is ignored, the next rule applies
        #expect(f.next(1, ["b": "no"]) == 2)
        // "end" with no ending step closes the survey.
        #expect(f.next(3, ["a": 2]) == nil)
        #expect(f.next(3, ["a": 8]) == 4)
        #expect(f.next(4, [:]) == nil)
        #expect(f.isLast(4, [:]))
    }

    @Test func personalText() {
        let fill = PersonalText.fill
        #expect(fill("Hi {{first_name | there}}!", [:]) == "Hi there!")
        #expect(fill("Hi {{first_name | there}}!", ["first_name": "Ada"]) == "Hi Ada!")
        #expect(fill("Hi {{first_name | there}}!", ["name": "  Grace Hopper "]) == "Hi Grace!")
        #expect(fill("Hi {{first_name|there}}", ["first_name": ""]) == "Hi there")
        #expect(fill("{{plan}} plan", [:]) == " plan")
        #expect(fill("{{seats | some}} seats", ["seats": 12]) == "12 seats")
        #expect(fill("{{score}}", ["score": 2.5]) == "2.5")
        #expect(fill("{{beta}}", ["beta": true]) == "true")
        #expect(fill("{{x | fallback}}", ["x": .array([1])]) == "fallback")
        #expect(fill("{{ company | your team }} rocks", ["company": "Tidewell"]) == "Tidewell rocks")
        #expect(fill("No braces", ["a": 1]) == "No braces")
        #expect(fill("{{Bad}} stays", [:]) == "{{Bad}} stays")
        #expect(fill("Ünïcödé {{first_name | ami}} ✓", [:]) == "Ünïcödé ami ✓")
    }

    @Test func strings() {
        #expect(Strings.resolve(locale: "de-AT")["next"] == "Weiter")
        #expect(Strings.resolve(locale: "ja")["next"] == "Next")
        #expect(Strings.resolve(locale: "es", overrides: ["close": "Salir"])["close"] == "Salir")
        #expect(Strings.resolve(locale: "en").count == Strings.table["en"]!.count)
        for lang in ["fr", "de", "es"] { #expect(Set(Strings.table[lang]!.keys) == Set(Strings.table["en"]!.keys), "\(lang) has every string") }
        #expect(Strings.fill("{time} left", ["time": "1:05"]) == "1:05 left")
        #expect(Strings.clock(65) == "1:05")
        #expect(Strings.clock(0.4) == "0:00")
        #expect(Strings.voiceAnswer(typed: "  ", seconds: 12.4) == "Voice note (0:12)")
        #expect(Strings.voiceAnswer(typed: "Too slow", seconds: 0.7) == "Too slow\n\nVoice note (0:01)")
        #expect(Strings.voiceAnswer(typed: " Just text ", seconds: nil) == "Just text")
    }
}
