import Foundation

/// A survey as `POST /api/v1/surveys/eligible` returns it (`Survey::publicPayload` on the server): already in the
/// person's language, with its look. Decoding is lenient: unknown fields are ignored, unknown question types kept.
public struct Survey: Decodable, Equatable, Sendable {
    public let id: String
    public let version: Int
    public let locale: String
    public let questions: [Question]
    public let look: Look
    /// The survey's own wording for built-in strings (`next`, `submit`, …), from its translations.
    public let ui: [String: String]
    public let delayMs: Int
    /// The workspace name, sent with surveys that offer voice notes (for the consent line).
    public let org: String?

    enum CodingKeys: String, CodingKey { case id, version, locale, questions, appearance, ui, delay_ms, org }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        locale = (try? c.decode(String.self, forKey: .locale)) ?? "en"
        questions = try c.decode([Question].self, forKey: .questions)
        look = (try? c.decode(Look.self, forKey: .appearance)) ?? Look()
        // {} or a map of strings; PHP may also send [] for an empty map.
        if let m = try? c.decode([String: RetainwiseValue].self, forKey: .ui) {
            var out: [String: String] = [:]
            for (k, v) in m { if let s = v.stringValue, !s.isEmpty { out[k] = s } }
            ui = out
        } else {
            ui = [:]
        }
        delayMs = max(0, min(60000, (try? c.decode(Int.self, forKey: .delay_ms)) ?? 0))
        org = try? c.decodeIfPresent(String.self, forKey: .org)
    }

    /// Builds a survey from the JSON payload (the `survey` object). For previews and tests.
    public static func decode(_ data: Data) throws -> Survey {
        try JSONDecoder().decode(Survey.self, from: data)
    }
}

public enum QuestionType: Equatable, Sendable {
    case nps, rating, stars, ces, single, multi, yesno, text, contact, message, button, thanks, redirect
    /// A type this version does not know. Shown as an open question, like the widget does.
    case other(String)

    init(raw: String) {
        switch raw {
        case "nps": self = .nps
        case "rating": self = .rating
        case "stars": self = .stars
        case "ces": self = .ces
        case "single": self = .single
        case "multi": self = .multi
        case "yesno": self = .yesno
        case "text": self = .text
        case "contact": self = .contact
        case "message": self = .message
        case "button": self = .button
        case "thanks": self = .thanks
        case "redirect": self = .redirect
        default: self = .other(raw)
        }
    }

    public var raw: String {
        switch self {
        case .nps: return "nps"
        case .rating: return "rating"
        case .stars: return "stars"
        case .ces: return "ces"
        case .single: return "single"
        case .multi: return "multi"
        case .yesno: return "yesno"
        case .text: return "text"
        case .contact: return "contact"
        case .message: return "message"
        case .button: return "button"
        case .thanks: return "thanks"
        case .redirect: return "redirect"
        case .other(let s): return s
        }
    }

    /// Steps that end the survey.
    public var isEnding: Bool { self == .thanks || self == .redirect }
}

public struct Option: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String

    enum CodingKeys: String, CodingKey { case id, label }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .id) { id = s } else { id = String(try c.decode(Int.self, forKey: .id)) }
        label = (try? c.decode(String.self, forKey: .label)) ?? id
    }
    public init(id: String, label: String) { self.id = id; self.label = label }
}

/// One condition: `{q?, op, value?}` (and `goto` for jumps).
public struct Rule: Decodable, Equatable, Sendable {
    public let q: String?
    public let op: String
    public let value: RetainwiseValue?
    public let goto: String?

    public init(q: String? = nil, op: String, value: RetainwiseValue? = nil, goto: String? = nil) {
        self.q = q; self.op = op; self.value = value; self.goto = goto
    }
}

/// `show_if` / `hide_if`: all or any of the rules.
public struct Condition: Decodable, Equatable, Sendable {
    public let matchAny: Bool
    public let rules: [Rule]

    enum CodingKeys: String, CodingKey { case match, rules }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        matchAny = (try? c.decode(String.self, forKey: .match)) == "any"
        rules = (try? c.decode([Rule].self, forKey: .rules)) ?? []
    }
    public init(matchAny: Bool, rules: [Rule]) { self.matchAny = matchAny; self.rules = rules }
}

public struct Question: Decodable, Equatable, Sendable {
    public let id: String
    public let type: QuestionType
    public let text: String
    public let body: String?
    public let required: Bool
    /// rating: 3–10 points.
    public let scale: Int
    /// `low` / `high` for scales, `yes` / `no` for yes-no questions.
    public let labels: [String: String]?
    public let options: [Option]
    public let placeholder: String?
    /// Button text (message, button).
    public let label: String?
    public let privacy: String?
    /// contact: any of name, email, phone, in order.
    public let fields: [String]
    public let url: String?
    public let promotersOnly: Bool
    /// message: an uploaded picture (asset id), served from `<apiHost>/media/<id>`.
    public let image: String?
    public let voice: Bool
    public let logic: [Rule]
    public let showIf: Condition?
    public let hideIf: Condition?

    enum CodingKeys: String, CodingKey {
        case id, type, text, body, required, scale, labels, options, placeholder, label, privacy, fields, url
        case promoters_only, image, voice, logic, show_if, hide_if
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let t = QuestionType(raw: try c.decode(String.self, forKey: .type))
        type = t
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        body = Question.nonEmpty(try? c.decode(String.self, forKey: .body))
        let noAnswer: Bool
        switch t {
        case .text, .contact, .button, .thanks, .redirect, .message, .other: noAnswer = true
        default: noAnswer = false
        }
        required = (try? c.decode(Bool.self, forKey: .required)) ?? !noAnswer
        scale = max(3, min(10, (try? c.decode(Int.self, forKey: .scale)) ?? 5))
        if let m = try? c.decode([String: RetainwiseValue].self, forKey: .labels) {
            var out: [String: String] = [:]
            for (k, v) in m { if let s = v.jsString { out[k] = s } }
            labels = out
        } else {
            labels = nil
        }
        options = (try? c.decode([Option].self, forKey: .options)) ?? []
        placeholder = Question.nonEmpty(try? c.decode(String.self, forKey: .placeholder))
        label = Question.nonEmpty(try? c.decode(String.self, forKey: .label))
        privacy = Question.nonEmpty(try? c.decode(String.self, forKey: .privacy))
        let f = (try? c.decode([String].self, forKey: .fields)) ?? []
        let known = f.filter { ["name", "email", "phone"].contains($0) }
        fields = known.isEmpty ? ["email"] : known
        url = Question.nonEmpty(try? c.decode(String.self, forKey: .url))
        promotersOnly = (try? c.decode(Bool.self, forKey: .promoters_only)) ?? false
        image = Question.nonEmpty(try? c.decode(String.self, forKey: .image))
        voice = (try? c.decode(Bool.self, forKey: .voice)) ?? false
        logic = (try? c.decode([Rule].self, forKey: .logic)) ?? []
        showIf = try? c.decodeIfPresent(Condition.self, forKey: .show_if)
        hideIf = try? c.decodeIfPresent(Condition.self, forKey: .hide_if)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s = s, !s.isEmpty else { return nil }
        return s
    }

    /// The lowest and highest point of a scale question (nps 0–10, ces 1–7, rating 1–scale, stars 1–5).
    public var range: ClosedRange<Int>? {
        switch type {
        case .nps: return 0...10
        case .ces: return 1...7
        case .rating: return 1...scale
        case .stars: return 1...5
        default: return nil
        }
    }

    /// Button and redirect targets the widget would follow: http(s) addresses or a path on the customer's site.
    public var safeURL: String? {
        guard let u = url, u.count <= 500 else { return nil }
        if u.range(of: #"^(https?://[^\s"'<>\\]+|/(?!/)[^\s"'<>\\]*)$"#, options: [.regularExpression, .caseInsensitive]) == nil { return nil }
        return u
    }
}

/// The company's privacy notice, shown under the survey: an optional line and an https link (`appearance.privacy`).
public struct PrivacyNotice: Equatable, Sendable {
    public let url: String
    /// At most 160 characters; may be empty.
    public let text: String

    public init?(url: String?, text: String? = nil) {
        guard let u = url, u.count <= 500,
              u.range(of: #"^https://[^\s"'<>\\]+$"#, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
        self.url = u
        self.text = String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
    }
}

/// The survey's look (`appearance` in the payload).
public struct Look: Decodable, Equatable, Sendable {
    /// bottom-right | bottom-left | modal | slide | banner. On mobile, modal is a centred card and the rest a bottom sheet.
    public let position: String
    /// #RRGGBB, brand blue by default.
    public let color: String
    /// Corner radius in points, 0–24.
    public let radius: Int
    /// light | dark | auto
    public let theme: String
    public let poweredBy: Bool
    /// sans | serif | rounded | mono, or nil for the system font.
    public let font: String?
    /// Logo asset id, served from `<apiHost>/media/<id>`.
    public let logo: String?
    /// The "Powered by retainwise" link on free plans.
    public let badge: String?
    /// The privacy notice link, when the company has one (Settings › Privacy).
    public let privacy: PrivacyNotice?

    public var isModal: Bool { position == "modal" }

    enum CodingKeys: String, CodingKey { case position, color, radius, theme, powered_by, font, logo, badge, privacy }
    private enum PrivacyKeys: String, CodingKey { case url, text }

    public init(position: String = "bottom-right", color: String = "#2846EB", radius: Int = 10, theme: String = "light",
                poweredBy: Bool = true, font: String? = nil, logo: String? = nil, badge: String? = nil,
                privacy: PrivacyNotice? = nil) {
        self.position = position; self.color = color; self.radius = radius; self.theme = theme
        self.poweredBy = poweredBy; self.font = font; self.logo = logo; self.badge = badge
        self.privacy = privacy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = (try? c.decode(String.self, forKey: .position)) ?? "bottom-right"
        let col = (try? c.decode(String.self, forKey: .color)) ?? ""
        color = col.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil ? col : "#2846EB"
        if let r = try? c.decode(Int.self, forKey: .radius) {
            radius = max(0, min(24, r))
        } else if let s = try? c.decode(String.self, forKey: .radius), let r = Int(s) {
            radius = max(0, min(24, r))
        } else {
            radius = 10
        }
        let th = (try? c.decode(String.self, forKey: .theme)) ?? "light"
        theme = ["light", "dark", "auto"].contains(th) ? th : "light"
        poweredBy = (try? c.decode(Bool.self, forKey: .powered_by)) ?? true
        let f = try? c.decode(String.self, forKey: .font)
        font = ["sans", "serif", "rounded", "mono"].contains(f ?? "") ? f : nil
        let l = try? c.decode(String.self, forKey: .logo)
        logo = Look.isAsset(l) ? l : nil
        let b = try? c.decode(String.self, forKey: .badge)
        badge = (b?.hasPrefix("https://") ?? false) ? b : nil
        let p = try? c.nestedContainer(keyedBy: PrivacyKeys.self, forKey: .privacy)
        privacy = PrivacyNotice(url: try? p?.decode(String.self, forKey: .url), text: try? p?.decode(String.self, forKey: .text))
    }

    /// The badge shows on free plans (a link), or when the survey asks for it.
    public var showsBadge: Bool { poweredBy || badge != nil }

    static func isAsset(_ s: String?) -> Bool {
        guard let s = s else { return false }
        return s.range(of: "^[0-9a-f-]{36}$", options: .regularExpression) != nil
    }

    /// Red, green, blue in 0…1, from `color`.
    public var rgb: (Double, Double, Double) {
        let hex = String(color.dropFirst())
        let n = Int(hex, radix: 16) ?? 0x2846EB
        return (Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255)
    }

    /// Dark text on light brand colours, white on dark ones (the widget's onColor()).
    public var onColorIsDark: Bool {
        let (r, g, b) = rgb
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6
    }
}
