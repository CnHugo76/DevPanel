import AppKit
import DevPanelKit
import SwiftUI

/// Resolve user accent, contrast and appearance through AppKit.
enum Theme {
    static let accent = Color(nsColor: .controlAccentColor)
    static let accent2 = accent
    static let accentSoft = accent.opacity(0.12)
    static let green = Color(nsColor: .systemGreen)
    static let greenSoft = green.opacity(0.12)
    static let red = Color(nsColor: .systemRed)
    static let redSoft = red.opacity(0.10)
    static let amber = Color(nsColor: .systemOrange)
    static let amberSoft = amber.opacity(0.10)
    static let purple = Color(nsColor: .systemPurple)
    static let text = Color(nsColor: .labelColor)
    static let text2 = Color(nsColor: .secondaryLabelColor)
    static let text3 = Color(nsColor: .tertiaryLabelColor)
    static let bar = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .textBackgroundColor)
    static let card2 = Color(nsColor: .controlBackgroundColor)
    static let line = Color(nsColor: .separatorColor).opacity(0.55)
    static let line2 = Color(nsColor: .separatorColor)
    static let window = Color(nsColor: .windowBackgroundColor)
    static let graySoft = Color.primary.opacity(0.05)
    static let sel = accentSoft

    static func border(_ c: Color) -> Color { c.opacity(0.35) }


    /// Tone of a status → (foreground, fill, border).
    static func colors(_ tone: DisplayTone) -> (fg: Color, bg: Color, border: Color) {
        switch tone {
        case .green: (green, greenSoft, green.opacity(0.35))
        case .red: (red, redSoft, red.opacity(0.35))
        case .amber, .amberStrong: (amber, amberSoft, amber.opacity(0.35))
        case .blue: (accent2, accentSoft, accent2.opacity(0.35))
        case .purple: (purple, .clear, purple.opacity(0.6))
        case .gray: (text2, graySoft, line2)
        }
    }

    static func process(_ index: Int) -> Color {
        Color(rgb: ProcessPalette.colors[index % ProcessPalette.colors.count])
    }

    static func color(for tone: StatusTone) -> Color {
        switch tone {
        case .positive: green
        case .warning: amber
        case .negative: red
        case .neutral: text3
        }
    }
}

extension NSColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    init(rgb: UInt32) { self.init(nsColor: NSColor(rgb: rgb)) }
}

/// Service identity, deliberately a vertical stroke rather than a status light.
struct ServiceIdentityMark: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(color)
            .frame(width: 3, height: 16)
            .accessibilityHidden(true)
    }
}
