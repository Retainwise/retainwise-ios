import SwiftUI
#if canImport(RetainwiseCore)
import RetainwiseCore
#endif

/// What goes under the question's title, per type. Matches the widget's step().
struct StepView: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme

    var body: some View {
        let q = model.question
        switch q.type {
        case .nps, .rating, .ces:
            ScaleQuestion(model: model, theme: theme)
        case .single:
            SingleQuestion(model: model, theme: theme)
        case .yesno:
            YesNoQuestion(model: model, theme: theme)
        case .stars:
            StarsQuestion(model: model, theme: theme)
        case .multi:
            MultiQuestion(model: model, theme: theme)
        case .contact:
            ContactQuestion(model: model, theme: theme)
        case .message:
            Footer(theme: theme, progress: model.progress) {
                PrimaryButton(theme: theme, title: q.label ?? model.t("next")) { model.answer(nil) }
            }
        case .button:
            ButtonStep(model: model, theme: theme)
        case .thanks, .redirect:
            EmptyView()
        case .text, .other:
            TextQuestion(model: model, theme: theme)
        }
    }
}

/// A short pause so the picked choice shows before the next question (the widget waits 160 ms).
private func soon(_ seconds: Double = 0.16, _ f: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: f)
}

// MARK: nps, rating, ces

struct ScaleQuestion: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @State private var picked: Int?
    @State private var width: CGFloat = 0
    private let gap: CGFloat = 5

    var body: some View {
        let q = model.question
        let values = Array(q.range ?? 1...5)
        let perRow = columns(values.count)
        let rows = stride(from: 0, to: values.count, by: perRow).map { Array(values[$0..<min($0 + perRow, values.count)]) }
        VStack(alignment: .leading, spacing: gap) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(rows[r], id: \.self) { v in
                        ChoiceButton(theme: theme, title: String(v), selected: picked == v, center: true, accessibility: label(v, values)) {
                            guard picked == nil else { return }
                            picked = v
                            soon { model.answer(.int(v)) }
                        }
                    }
                    // Keep the short last row's buttons the same width as the first row's.
                    ForEach(0..<(perRow - rows[r].count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, minHeight: 44) }
                }
            }
            if let low = q.labels?["low"], let high = q.labels?["high"] {
                HStack {
                    Text(low)
                    Spacer(minLength: 8)
                    Text(high).multilineTextAlignment(.trailing)
                }
                .font(theme.font(.caption))
                .foregroundColor(theme.muted)
                .padding(.top, 2)
                .accessibilityHidden(true) // read with the first and last buttons instead
            }
            if let p = model.progress {
                Text(p).font(theme.font(.caption)).foregroundColor(theme.muted).padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { width = g.size.width }
                .onChange(of: g.size.width) { w in width = w }
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.personal(q.text))
    }

    /// One row when every button can be 44 pt wide, else two rows (0–5, 6–10 on a phone). Before the width is
    /// known, scales over 7 points start on two rows so nothing ever overflows.
    private func columns(_ n: Int) -> Int {
        guard n > 1 else { return n }
        guard width > 0 else { return n > 7 ? (n + 1) / 2 : n }
        let w = (width - gap * CGFloat(n - 1)) / CGFloat(n)
        return w >= 44 ? n : (n + 1) / 2
    }

    private func label(_ v: Int, _ values: [Int]) -> String {
        let q = model.question
        if v == values.first, let l = q.labels?["low"], !l.isEmpty { return "\(v), \(l)" }
        if v == values.last, let h = q.labels?["high"], !h.isEmpty { return "\(v), \(h)" }
        return String(v)
    }
}

// MARK: single, yes/no

struct SingleQuestion: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @State private var picked: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.question.options) { o in
                ChoiceButton(theme: theme, title: o.label, selected: picked == o.id) {
                    guard picked == nil else { return }
                    picked = o.id
                    soon { model.answer(.string(o.id)) }
                }
            }
            if let p = model.progress {
                Text(p).font(theme.font(.caption)).foregroundColor(theme.muted).padding(.top, 8)
            }
        }
    }
}

struct YesNoQuestion: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @State private var picked: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(["yes", "no"], id: \.self) { y in
                    ChoiceButton(theme: theme, title: model.question.labels?[y].flatMap { $0.isEmpty ? nil : $0 } ?? model.t(y), selected: picked == y, center: true) {
                        guard picked == nil else { return }
                        picked = y
                        soon { model.answer(.string(y)) }
                    }
                }
            }
            if let p = model.progress {
                Text(p).font(theme.font(.caption)).foregroundColor(theme.muted).padding(.top, 8)
            }
        }
    }
}

// MARK: stars

struct StarsQuestion: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @State private var picked: Int?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 28

    var body: some View {
        let q = model.question
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { v in
                    Button(action: { pick(v) }) {
                        Image(systemName: (picked ?? 0) >= v ? "star.fill" : "star")
                            .font(.system(size: size))
                            .foregroundColor((picked ?? 0) >= v ? theme.accent : theme.muted.opacity(0.7)) // 3:1 against the card
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(v) \(model.t("stars"))")
                    .accessibilityAddTraits(picked == v ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(model.personal(q.text))
            Footer(theme: theme, progress: model.progress) {
                PrimaryButton(theme: theme, title: model.isLast ? model.t("submit") : model.t("next"), enabled: picked != nil || !q.required) {
                    model.answer(picked.map { .int($0) })
                }
            }
        }
    }

    /// A tap picks and moves on; with VoiceOver it only picks, and Next moves on (like keyboard use on the web).
    private func pick(_ v: Int) {
        picked = v
        if !voiceOver { soon(0.2) { model.answer(.int(v)) } }
    }
}

// MARK: multi

struct MultiQuestion: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @State private var picked: Set<String> = []

    var body: some View {
        let q = model.question
        VStack(alignment: .leading, spacing: 6) {
            ForEach(q.options) { o in
                let on = picked.contains(o.id)
                Button(action: { if on { picked.remove(o.id) } else { picked.insert(o.id) } }) {
                    HStack(spacing: 10) {
                        Image(systemName: on ? "checkmark.square.fill" : "square")
                            .foregroundColor(on ? theme.accent : theme.muted)
                            .accessibilityHidden(true)
                        Text(o.label).font(theme.font(.body)).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: theme.small, style: .continuous).stroke(on ? theme.accent : theme.line, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(o.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Footer(theme: theme, progress: model.progress) {
                // Like the widget, a multiple choice always says Next.
                PrimaryButton(theme: theme, title: model.t("next"), enabled: !q.required || !picked.isEmpty) {
                    model.answer(.array(q.options.filter { picked.contains($0.id) }.map { .string($0.id) }))
                }
            }
        }
    }
}

// MARK: contact

struct ContactQuestion: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @State private var values: [String: String] = [:]

    var body: some View {
        let q = model.question
        VStack(alignment: .leading, spacing: 10) {
            ForEach(q.fields, id: \.self) { f in
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.t(f)).font(theme.font(.caption)).foregroundColor(theme.muted).accessibilityHidden(true)
                    field(f)
                        .font(theme.font(.body))
                        .padding(.horizontal, 11)
                        .frame(minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: theme.small, style: .continuous).stroke(theme.line, lineWidth: 1))
                        .accessibilityLabel(model.t(f))
                }
            }
            if let p = q.privacy {
                Text(p).font(theme.font(.caption)).foregroundColor(theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Footer(theme: theme, progress: model.progress) {
                PrimaryButton(theme: theme, title: model.isLast ? model.t("submit") : model.t("next"), enabled: valid) {
                    let o = filled
                    model.answer(o.isEmpty ? nil : .object(o.mapValues { .string($0) }))
                }
            }
        }
    }

    private func binding(_ f: String) -> Binding<String> {
        Binding(get: { values[f] ?? "" }, set: { values[f] = String($0.prefix(f == "name" ? 120 : 200)) })
    }

    @ViewBuilder private func field(_ f: String) -> some View {
        #if os(iOS)
        TextField("", text: binding(f))
            .keyboardType(f == "email" ? .emailAddress : f == "phone" ? .phonePad : .default)
            .textContentType(f == "email" ? .emailAddress : f == "phone" ? .telephoneNumber : .name)
            .textInputAutocapitalization(f == "name" ? .words : .never)
            .disableAutocorrection(f != "name")
        #else
        TextField("", text: binding(f))
        #endif
    }

    private var filled: [String: String] {
        var o: [String: String] = [:]
        for f in model.question.fields {
            let v = (values[f] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { o[f] = v }
        }
        return o
    }

    /// Required: every field. Always: what is typed must be a real email or phone number (the server checks too).
    private var valid: Bool {
        let q = model.question
        for f in q.fields {
            let v = (values[f] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { if q.required { return false } else { continue } }
            if f == "email" && v.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) == nil { return false }
            if f == "phone" && (v.range(of: #"^\+?[0-9()\-.\s]{5,30}$"#, options: .regularExpression) == nil || v.filter(\.isNumber).count < 5) { return false }
        }
        return true
    }
}

// MARK: button

struct ButtonStep: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        let q = model.question
        Footer(theme: theme, progress: model.progress) {
            Button(action: { model.answer(nil) }) {
                Text(model.t("skip")).font(theme.font(.subheadline)).foregroundColor(theme.muted).frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            PrimaryButton(theme: theme, title: model.personal(q.label ?? model.t("next"))) {
                if let url = model.link(q), !model.session.isPreview { openURL(url) }
                model.answer(.bool(true))
            }
            .accessibilityAddTraits(model.link(q) != nil ? .isLink : [])
        }
    }
}

// MARK: open question (and unknown types)

struct TextQuestion: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @State private var text = ""
    #if os(iOS)
    @StateObject private var voice = VoiceRecorder()
    #endif

    /// Voice notes: the survey asks for them, the server takes them and the app declares the microphone.
    private var offersVoice: Bool {
        #if os(iOS)
        return VoiceRecorder.isAvailable && (voice.phase != .idle || model.session.takesVoice(model.index)) // never pulled away mid-recording
        #else
        return false
        #endif
    }

    var body: some View {
        let q = model.question
        let hint = Strings.placeholder(q.placeholder, voice: offersVoice, fallback: model.t("type"))
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(theme.font(.body))
                    .clearEditorBackground()
                    .frame(minHeight: 84)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .accessibilityLabel(model.personal(q.text))
                    .accessibilityHint(hint)
                if text.isEmpty {
                    Text(hint)
                        .font(theme.font(.body))
                        .foregroundColor(theme.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(theme.bg)
            .overlay(RoundedRectangle(cornerRadius: theme.small, style: .continuous).stroke(theme.line, lineWidth: 1))
            .onChange(of: text) { v in if v.count > 5000 { text = String(v.prefix(5000)) } }
            #if os(iOS)
            if offersVoice {
                VoiceNoteView(recorder: voice, theme: theme, strings: model.session.strings, org: model.survey.org)
                    .padding(.top, 10)
            }
            #endif
            Footer(theme: theme, progress: model.progress) {
                PrimaryButton(theme: theme, title: model.isLast ? model.t("submit") : model.t("next"), enabled: ready) { send() }
            }
        }
        #if os(iOS)
        .onDisappear { voice.destroy() } // deletes a recording that was not sent
        #endif
    }

    private var ready: Bool {
        let typed = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        #if os(iOS)
        if voice.isBusy { return false }
        return !model.question.required || typed || voice.hasRecording
        #else
        return !model.question.required || typed
        #endif
    }

    private func send() {
        guard ready else { return }
        #if os(iOS)
        let answer = Strings.voiceAnswer(typed: text, seconds: voice.hasRecording ? voice.duration : nil)
        let clip = voice.take()
        voice.destroy()
        #else
        let answer = Strings.voiceAnswer(typed: text, seconds: nil)
        let clip: VoiceClip? = nil
        #endif
        model.answer(.string(answer), voice: clip)
    }
}
