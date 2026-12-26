import SwiftUI
#if canImport(RetainwiseCore)
import RetainwiseCore
#endif

/// The survey: a card in a bottom sheet, or centred over a dimmed backdrop for `position: modal`.
struct SurveyView: View {
    @ObservedObject var model: SurveyModel
    let modal: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        let theme = Theme(look: model.survey.look, colorScheme: scheme)
        Group {
            if modal {
                ZStack {
                    Color.black.opacity(0.45).ignoresSafeArea().accessibilityHidden(true)
                    GeometryReader { geo in
                        ScrollView {
                            SurveyCard(model: model, theme: theme)
                                .background(theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: theme.radius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: theme.radius, style: .continuous).stroke(theme.line, lineWidth: 1))
                                .shadow(color: Color.black.opacity(0.16), radius: 20, x: 0, y: 12)
                                .frame(maxWidth: 440)
                                .padding(12)
                                .frame(width: geo.size.width)
                                .frame(minHeight: geo.size.height)
                        }
                    }
                }
                .accessibilityAddTraits(.isModal)
            } else {
                ScrollView {
                    SurveyCard(model: model, theme: theme)
                }
                .background(theme.bg.ignoresSafeArea())
            }
        }
        .foregroundColor(theme.fg)
        .onAppear {
            let open = openURL
            model.openURL = { open($0) }
        }
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct SurveyCard: View {
    @ObservedObject var model: SurveyModel
    let theme: Theme
    @AccessibilityFocusState private var titleFocused: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        let q = model.question
        VStack(alignment: .leading, spacing: 0) {
            if let logo = model.mediaURL(model.survey.look.logo) {
                AsyncImage(url: logo) { img in img.resizable().scaledToFit() } placeholder: { Color.clear }
                    .frame(maxWidth: 140, maxHeight: 28, alignment: .leading)
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
            }
            if q.type == .message, let img = model.mediaURL(q.image) {
                AsyncImage(url: img) { i in i.resizable().scaledToFit() } placeholder: { theme.sub.frame(height: 120) }
                    .clipShape(RoundedRectangle(cornerRadius: theme.small, style: .continuous))
                    .padding(.bottom, 12)
                    .padding(.trailing, 36)
                    .accessibilityHidden(true)
            }
            if q.type == .thanks {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Theme.hex(0x1F9D55))
                    .font(.system(size: 40))
                    .padding(.top, 8)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .top, spacing: 8) {
                Text(model.personal(q.type == .redirect && q.text.isEmpty ? "…" : q.text))
                    .font(theme.font(.headline, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                    .padding(.top, 10)
                Button(action: { model.close() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.t("close"))
                .padding(.trailing, -10)
            }
            if let body = q.body {
                Text(model.personal(body))
                    .font(theme.font(.subheadline))
                    .foregroundColor(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            } else if q.type == .thanks, !model.t("sent").isEmpty {
                // A thank-you without words of its own under it says that the answer went off.
                Text(model.t("sent"))
                    .font(theme.font(.subheadline))
                    .foregroundColor(theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            StepView(model: model, theme: theme)
                .id(model.stepId) // fresh state per question: nothing of the last one is kept
                .padding(.top, model.isEnding ? 0 : 14)
            if let notice = model.survey.look.privacy, let url = URL(string: notice.url) {
                privacy(notice, url).padding(.top, 14)
            }
            if model.survey.look.showsBadge {
                badge.frame(maxWidth: .infinity).padding(.top, 14)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
        .onPreferenceChange(HeightKey.self) { h in model.setHeight(h) }
        .onAppear { focusTitle() }
        .onChange(of: model.stepId) { _ in focusTitle() }
    }

    /// Screen readers start each new question at its title.
    private func focusTitle() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { titleFocused = true }
    }

    /// The company's own line, then "Privacy notice". The whole line opens the page in the browser.
    private func privacy(_ notice: PrivacyNotice, _ url: URL) -> some View {
        let link = Text(model.t("privacy")).underline()
        return Button(action: { openURL(url) }) {
            (notice.text.isEmpty ? link : Text(notice.text + " ") + link)
                .font(theme.font(.caption))
                .foregroundColor(theme.muted)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((notice.text.isEmpty ? "" : notice.text + " ") + model.t("privacy"))
        .accessibilityAddTraits(.isLink)
    }

    @ViewBuilder private var badge: some View {
        let label = HStack(spacing: 4) {
            Text(model.t("by")).foregroundColor(theme.muted)
            RetainwiseMark().fill(Theme.hex(0x2846EB)).frame(width: 13, height: 10)
            Text("retainwise").fontWeight(.semibold).foregroundColor(theme.fg)
        }
        .font(theme.font(.caption2))
        .accessibilityElement(children: .ignore)
        if let b = model.survey.look.badge, let url = URL(string: b) {
            Button(action: { openURL(url) }) { label.frame(minHeight: 44) }
                .buttonStyle(.plain)
                .accessibilityLabel(model.t("by") + " retainwise")
                .accessibilityAddTraits(.isLink)
        } else {
            label.accessibilityLabel(model.t("by") + " retainwise")
        }
    }
}

/// The retainwise mark (public/assets/brand/logo-mark.svg), always in the brand blue: the "Powered by" line.
struct RetainwiseMark: Shape {
    func path(in r: CGRect) -> Path {
        let x = r.width / 80, y = r.height / 60
        func at(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: r.minX + a * x, y: r.minY + b * y) }
        var p = Path()
        p.addLines([at(40, 0), at(0, 40), at(23.6, 40)])
        p.closeSubpath()
        p.addLines([at(40, 0), at(80, 40), at(56, 40), at(40, 60)])
        p.closeSubpath()
        return p
    }
}

// MARK: building blocks

/// "2 of 5" on the left, the buttons on the right.
struct Footer<Trailing: View>: View {
    let theme: Theme
    let progress: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let p = progress {
                Text(p).font(theme.font(.caption)).foregroundColor(theme.muted)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.top, 14)
    }
}

struct PrimaryButton: View {
    let theme: Theme
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(theme.font(.body, .semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .foregroundColor(theme.onAccent)
                .background(theme.accent.opacity(enabled ? 1 : 0.45))
                .clipShape(RoundedRectangle(cornerRadius: theme.small, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// A bordered choice that fills with the brand colour when picked.
struct ChoiceButton: View {
    let theme: Theme
    let title: String
    let selected: Bool
    var center = false
    var accessibility: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(theme.font(.body, center ? .medium : .regular))
                .multilineTextAlignment(center ? .center : .leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: center ? .center : .leading)
                .padding(.horizontal, center ? 0 : 12)
                .foregroundColor(selected ? theme.onAccent : theme.fg)
                .background(selected ? theme.accent : theme.bg)
                .overlay(RoundedRectangle(cornerRadius: theme.small, style: .continuous).stroke(selected ? theme.accent : theme.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: theme.small, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension View {
    /// TextEditor draws its own background until iOS 16; hide it where possible so the survey's colours show.
    @ViewBuilder func clearEditorBackground() -> some View {
        if #available(iOS 16.0, macOS 13.0, *) {
            self.scrollContentBackground(.hidden)
        } else {
            self
        }
    }
}
