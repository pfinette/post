import AppKit
import SwiftUI

// Doit's flat-form tokens, Paper in light mode and graphite in dark. Amber is
// the one signal, for mail handled in this round.

enum Theme {
    static let screenNS = dynNS(0xF8F8F5, 0x252629)
    static let screen = Color(nsColor: screenNS)
    static let text = dyn(0x1C1C1B, 0xECEAE4)
    static let dim = dyn(0x66645F, 0xA3A4A8)
    static let faint = dyn(0x7A7872, 0x8A8C92)
    static let btnOff = dyn(0x8F8B82, 0x55575C)
    static let unlit = dyn(0xE6E5E0, 0x3B3D42)
    static let rowLine = dyn(0xECEBE6, 0x323439)
    static let rowSel = dyn(0xEEEDE8, 0x34363B)
    static let rowHi = dyn(0xF2F1EC, 0x2E3034)
    static let accentFill = dyn(0xF0A020, 0xFFB020)
    /// Amber as text, darkened on Paper to pass 4.5:1.
    static let accentText = dyn(0x8A5B00, 0xFFB020)
    static let alarm = dyn(0xB5342B, 0xFF6B5B)
    /// The floating button keeps the Bundespost colors: RAL 1032 broom yellow and the mark's black.
    static let postYellow = Color(nsColor: rgb(0xDDB20F))
    static let postBlack = Color(nsColor: rgb(0x231F20))
    static let postRed = Color(nsColor: rgb(0xB5342B))

    static func din(_ size: CGFloat) -> Font {
        Font(NSFont(name: "DINAlternate-Bold", size: size) ?? .systemFont(ofSize: size, weight: .semibold))
    }

    static func mono(_ size: CGFloat) -> Font { .system(size: size, design: .monospaced) }
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }

    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: dynNS(light, dark))
    }

    private static func dynNS(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { a in rgb(a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) }
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// A tracked uppercase word, as printed on the device.
struct Word: View {
    let text: String
    var font = Theme.din(11)
    var tracking: CGFloat = 1.2
    var color = Theme.dim

    var body: some View {
        Text(text).font(font).tracking(tracking).textCase(.uppercase).foregroundStyle(color).lineLimit(1)
    }
}

/// A printed label under a control, on one shared baseline.
struct Printed<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            content
            Word(text: label, font: Theme.din(10)).frame(height: 14)
        }
    }
}

/// A word that works as a button.
struct WordButton: View {
    let title: String
    var signal = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Word(text: title, color: signal ? Theme.accentText : (enabled ? Theme.text : Theme.btnOff))
                .frame(minHeight: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(Pressed())
        .disabled(!enabled)
    }

    private struct Pressed: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.5 : 1)
        }
    }
}
