import Foundation

/// Survey logic, ported from the widget (test, cond, shown, from, next): only-show-if, hide-if, promoters only and
/// forward jumps. Answers are keyed by question id; a missing key means "skipped".
public struct SurveyFlow: Sendable {
    public let questions: [Question]

    public init(questions: [Question]) { self.questions = questions }

    /// One rule against one answer (nil = not answered). JavaScript comparison semantics, like the widget.
    public static func test(_ r: Rule, _ v: RetainwiseValue?) -> Bool {
        let list = r.value?.arrayValue ?? []
        switch r.op {
        case "answered": return v != nil
        case "skipped": return v == nil
        case "eq":
            guard let v = v else { return false }
            if let a = v.arrayValue { return a.contains { strictEquals($0, r.value) } }
            return looseEquals(v, r.value)
        case "neq":
            guard let v = v else { return true }
            return !looseEquals(v, r.value)
        case "in": return values(v).contains { y in list.contains { strictEquals($0, y) } }
        case "not_in": return !values(v).contains { y in list.contains { strictEquals($0, y) } }
        case "contains":
            guard let s = v?.stringValue, let needle = r.value?.jsString ?? (r.value == nil ? "undefined" : nil) else { return false }
            return s.lowercased().contains(needle.lowercased())
        case "gt", "gte", "lt", "lte":
            guard let a = number(v), let n = ruleNumber(r.value) else { return false }
            switch r.op {
            case "gt": return a > n
            case "gte": return a >= n
            case "lt": return a < n
            default: return a <= n
            }
        default: return false
        }
    }

    /// `[].concat(v)`
    private static func values(_ v: RetainwiseValue?) -> [RetainwiseValue?] {
        guard let v = v else { return [nil] }
        if let a = v.arrayValue { return a }
        return [v]
    }

    /// `===`: same kind and value; numbers compare as numbers.
    static func strictEquals(_ a: RetainwiseValue?, _ b: RetainwiseValue?) -> Bool {
        guard let a = a, let b = b else { return a == nil && b == nil }
        if let x = a.numberValue, let y = b.numberValue { return x == y }
        return a == b
    }

    /// `==` for the scalars answers hold: numbers and numeric strings compare as numbers, booleans as 0/1.
    static func looseEquals(_ a: RetainwiseValue, _ b: RetainwiseValue?) -> Bool {
        guard let b = b else { return false } // undefined == anything but null/undefined is false
        if a.isNull || b.isNull { return a.isNull && b.isNull }
        if case .string(let x) = a, case .string(let y) = b { return x == y }
        if a.arrayValue != nil || a.objectValue != nil || b.arrayValue != nil || b.objectValue != nil {
            // An array compared with a scalar: JavaScript turns the array into "a,b". Enough for one-item lists.
            if let arr = a.arrayValue, arr.count == 1 { return looseEquals(arr[0], b) }
            return false
        }
        guard let x = jsNumber(a), let y = jsNumber(b) else { return false }
        return x == y
    }

    /// Number(v) for scalars; nil for NaN.
    private static func jsNumber(_ v: RetainwiseValue) -> Double? {
        switch v {
        case .int, .double: return v.numberValue
        case .bool(let b): return b ? 1 : 0
        case .null: return 0
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return 0 }
            return Double(t)
        case .array(let a):
            if a.isEmpty { return 0 }
            if a.count == 1 { return jsNumber(a[0]) }
            return nil
        case .object: return nil
        }
    }

    /// The answer side of gt/gte/lt/lte: undefined compares false.
    private static func number(_ v: RetainwiseValue?) -> Double? {
        guard let v = v else { return nil }
        return jsNumber(v)
    }

    /// Number(r.value): undefined is NaN.
    private static func ruleNumber(_ v: RetainwiseValue?) -> Double? {
        guard let v = v else { return nil }
        return jsNumber(v)
    }

    /// show_if / hide_if: all or any.
    public static func cond(_ c: Condition, _ answers: [String: RetainwiseValue]) -> Bool {
        for r in c.rules {
            let ok = test(r, r.q.flatMap { answers[$0] })
            if c.matchAny == ok { return ok }
        }
        return !c.matchAny
    }

    /// Is step `j` shown, given the answers so far?
    public func shown(_ j: Int, _ answers: [String: RetainwiseValue]) -> Bool {
        let q = questions[j]
        if let c = q.showIf, !SurveyFlow.cond(c, answers) { return false }
        if let c = q.hideIf, SurveyFlow.cond(c, answers) { return false }
        if q.promotersOnly {
            return questions.contains { y in y.type == .nps && (answers[y.id]?.numberValue ?? -1) >= 9 }
        }
        return true
    }

    /// The first shown step at or after `j`, or nil.
    public func from(_ j: Int, _ answers: [String: RetainwiseValue]) -> Int? {
        var j = j
        while j < questions.count && !shown(j, answers) { j += 1 }
        return j < questions.count ? j : nil
    }

    public func index(of id: String) -> Int? { questions.firstIndex { $0.id == id } }

    /// The step after `i`: the first matching jump (forward only, or to the end), else the next shown step. nil = close.
    public func next(_ i: Int, _ answers: [String: RetainwiseValue]) -> Int? {
        let q = questions[i]
        for r in q.logic {
            guard SurveyFlow.test(r, answers[r.q ?? q.id]) else { continue }
            if r.goto == "end" {
                var m = i + 1
                while m < questions.count {
                    if questions[m].type.isEnding && shown(m, answers) { return m }
                    m += 1
                }
                return nil
            }
            if let g = r.goto.flatMap(index(of:)), g > i { return from(g, answers) } // logic only jumps forward
        }
        return from(i + 1, answers)
    }

    /// True when `next` leads to the end (the button says Submit).
    public func isLast(_ i: Int, _ answers: [String: RetainwiseValue]) -> Bool {
        guard let n = next(i, answers) else { return true }
        return questions[n].type.isEnding
    }

    /// Steps that ask something (everything but the endings), for "2 of 5".
    public var stepCount: Int { questions.filter { !$0.type.isEnding }.count }

    /// The position of step `i` among the asking steps, from 1.
    public func stepNumber(_ i: Int) -> Int {
        guard i >= 0 else { return 0 }
        return questions.prefix(i + 1).filter { !$0.type.isEnding }.count
    }
}

/// `{{first_name | there}}`: a trait from identify, else the fallback. Plain text only.
public enum PersonalText {
    private static let re = try? NSRegularExpression(pattern: #"\{\{\s*([a-z][a-z0-9_]*)\s*(?:\|\s*([^}]*?)\s*)?\}\}"#)

    public static func fill(_ s: String, traits: [String: RetainwiseValue]) -> String {
        guard let re = re, s.contains("{{") else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let key = ns.substring(with: m.range(at: 1))
            let fb = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : ""
            var v = traits[key]
            if (v == nil || v == .null || v == .string("")) && key == "first_name", let name = traits["name"]?.stringValue {
                v = .string(name.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: " ").first ?? "")
            }
            if let t = v?.jsString, !t.isEmpty { out += t } else { out += fb }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}
