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
    /// Keycaps sit a step lighter than the screen. The lit key's legend is ink, since white fails on amber.
    static let keyFace = dyn(0xFFFFFF, 0x34363B)
    static let keyEdge = dyn(0xD3D0C8, 0x4A4D53)
    static let onAccent = dyn(0x1C1C1B, 0x1C1C1B)
    /// A switch's raised position, lighter than its track in both themes.
    static let thumb = dyn(0xFFFFFF, 0x55595F)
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

/// A key: its legend on a capsule. The lit one is the main action on the screen.
struct TextKey: View {
    let title: String
    var signal = false
    var enabled = true
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(KeyStyle(signal: signal, enabled: enabled, compact: compact))
            .disabled(!enabled)
    }
}

private struct KeyStyle: ButtonStyle {
    let signal: Bool
    let enabled: Bool
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        let lit = signal && enabled
        configuration.label
            .font(Theme.din(compact ? 10 : 11))
            .tracking(1)
            .textCase(.uppercase)
            .lineLimit(1)
            .foregroundStyle(lit ? Theme.onAccent : enabled ? Theme.text : Theme.btnOff)
            .padding(.horizontal, compact ? 8 : 12)
            .frame(height: compact ? 20 : 26)
            .background(Capsule().fill(lit ? Theme.accentFill : Theme.keyFace))
            .overlay(Capsule().strokeBorder(lit ? Theme.accentText.opacity(0.5) : Theme.keyEdge, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }
}

/// A switch with its positions printed on it. The selected one is a raised thumb on an unlit track.
struct PositionSwitch: View {
    let positions: [String]
    let selected: Int
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(positions.enumerated()), id: \.offset) { i, title in
                let on = i == selected
                Button { choose(i) } label: {
                    Text(title).font(Theme.din(10)).tracking(1)
                        .foregroundStyle(on ? Theme.text : Theme.dim)
                        .padding(.horizontal, 12)
                        .frame(height: 20)
                        .background(Capsule().fill(on ? Theme.thumb : .clear))
                        .overlay(Capsule().strokeBorder(on ? Theme.keyEdge : .clear, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.unlit))
        .fixedSize()
    }
}
