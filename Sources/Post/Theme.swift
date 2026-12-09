import AppKit
import SwiftUI

// Paper and ink in IBM Plex Sans. Bundespost yellow marks Send and nothing else.

enum Theme {
    static let paperNS = dynNS(0xFFFFFF, 0x1E1F22)
    static let paper = Color(nsColor: paperNS)
    static let ink = dyn(0x1C1C1C, 0xEDEDEA)
    /// Secondary text. 5:1 on paper in both themes.
    static let pencil = dyn(0x6E6E6B, 0x9C9DA1)
    static let rule = dyn(0xE7E7E4, 0x303135)
    static let cap = dyn(0xD3D3CF, 0x4A4C51)
    static let sel = dyn(0xF2F2EF, 0x2B2C30)
    static let hover = dyn(0xF8F8F6, 0x242528)
    static let alarm = dyn(0xB5342B, 0xFF6B5B)
    /// RAL 1032 broom yellow and the posthorn's black, the same in both themes.
    static let postYellow = Color(nsColor: rgb(0xDDB20F))
    static let postBlack = Color(nsColor: rgb(0x231F20))

    /// IBM Plex Sans, bundled in Contents/Resources/Fonts. SwiftUI falls back to the system font if it fails to load.
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("IBM Plex Sans", size: size).weight(weight)
    }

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

/// A key printed as a keycap, then the word for what it does. A click does what the key does.
/// It never takes keyboard focus, so Space can't press it.
struct Hint: View {
    let key: String
    let label: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(key)
                    .font(Theme.sans(11, .medium))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 21, minHeight: 21)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.paper))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.cap))
                    .overlay(alignment: .bottom) { Theme.cap.frame(height: 1).padding(.horizontal, 2) }
                Text(label).font(Theme.sans(13)).foregroundStyle(Theme.pencil)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

/// A plain key with its word on it, for the rare action that has no letter.
struct Key: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.sans(13, .medium))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 5).fill(Theme.paper))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.cap))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The one yellow key. ⌘↵ reaches it through the app's key handler. It never takes focus, so Space can't send.
struct SendKey: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text("Send").font(Theme.sans(13, .semibold))
                Text("⌘↵").font(Theme.sans(13, .medium)).opacity(0.65)
            }
            .foregroundStyle(Theme.postBlack)
            .padding(.leading, 14)
            .padding(.trailing, 12)
            .frame(height: 30)
            .background(Theme.postYellow)
            .overlay(alignment: .bottom) { Color.black.opacity(0.14).frame(height: 2) }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel("Send")
    }
}
