import SwiftUI
#if canImport(RetainwiseCore)
import RetainwiseCore
#endif

/// The survey's `look` as SwiftUI colours and fonts: the same palette as the widget (light and dark).
struct Theme {
    let look: Look
    let dark: Bool

    init(look: Look, colorScheme: ColorScheme) {
        self.look = look
        switch look.theme {
        case "dark": dark = true
        case "auto": dark = colorScheme == .dark
        default: dark = false
        }
    }

    var accent: Color { let (r, g, b) = look.rgb; return Color(red: r, green: g, blue: b) }
    var onAccent: Color { look.onColorIsDark ? Theme.hex(0x0B0D12) : .white }
    var fg: Color { Theme.hex(dark ? 0xF2F2F3 : 0x0B0D12) }
    var muted: Color { Theme.hex(dark ? 0xA3A7B0 : 0x5B606B) }
    var bg: Color { Theme.hex(dark ? 0x17181C : 0xFFFFFF) }
    var line: Color { Theme.hex(dark ? 0x2C2E35 : 0xE3E2DD) }
    var sub: Color { Theme.hex(dark ? 0x23252B : 0xF4F3EF) }

    /// The survey's corner radius, and the smaller one for buttons and fields (60 %, like the widget).
    var radius: CGFloat { CGFloat(look.radius) }
    var small: CGFloat { CGFloat(look.radius) * 0.6 }

    var design: Font.Design {
        switch look.font {
        case "serif": return .serif
        case "rounded": return .rounded
        case "mono": return .monospaced
        default: return .default
        }
    }

    /// Text styles scale with Dynamic Type.
    func font(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        Font.system(style, design: design).weight(weight)
    }

    static func hex(_ n: Int) -> Color {
        Color(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }

    static func rgb(_ n: Int) -> (Double, Double, Double) {
        (Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255)
    }
}
