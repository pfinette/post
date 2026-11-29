import AppKit
import SwiftUI

// The whole window is the screen. Between rounds Post shows only the
// floating button.

struct RootView: View {
    @ObservedObject var c: Carrier

    var body: some View {
        Full(c: c)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.screen)
        .ignoresSafeArea()
    }
}

private let clockFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
}()

private func clock(_ d: Date?) -> String {
    d.map(clockFormat.string) ?? "--:--"
}

/// The posthorn in a ring that fills as the next round nears. Click to open Post, drag to move it.
struct FloatButton: View {
    @ObservedObject var c: Carrier
    let panel: NSPanel
    @State private var grab: (mouse: NSPoint, origin: NSPoint)?

    /// The Bundespost posthorn, drawn from its SVG so it stays sharp at any size.
    static let horn: NSImage? = {
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/posthorn.svg").standardized
        return NSImage(contentsOf: Bundle.main.url(forResource: "posthorn", withExtension: "svg") ?? dev)
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { t in
            let every = Double(c.saved.every * 60)
            let gone = min(max(1 - c.next.timeIntervalSince(t.date) / every, 0), 1)
            // Bundespost yellow and black in both themes, like the original mark.
            ZStack {
                Circle().fill(Theme.postYellow)
                Circle().inset(by: 3.5).stroke(Theme.postBlack.opacity(0.18), lineWidth: 3)
                Circle().inset(by: 3.5)
                    .trim(from: 0, to: c.error == nil ? gone : 1)
                    .stroke(c.error == nil ? Theme.postBlack : Theme.postRed, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let h = Self.horn {
                    Image(nsImage: h).resizable().scaledToFit().frame(width: 22)
                }
            }
        }
        .frame(width: Keeper.button.width, height: Keeper.button.height)
        .contentShape(Circle())
        .gesture(
            // Screen coordinates, because the panel moves under the gesture's own frame.
            DragGesture(minimumDistance: 3)
                .onChanged { _ in
                    let mouse = NSEvent.mouseLocation
                    let g = grab ?? (mouse, panel.frame.origin)
                    grab = g
                    panel.setFrameOrigin(NSPoint(x: g.origin.x + mouse.x - g.mouse.x, y: g.origin.y + mouse.y - g.mouse.y))
                }
                .onEnded { _ in grab = nil }
        )
        .onTapGesture { c.peek = true }
        .help(c.error ?? "Next delivery \(clock(c.next)). Click to open Post.")
        .accessibilityElement()
        .accessibilityLabel(c.error == nil ? "Post, next delivery \(clock(c.next))" : "Post, error")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { c.peek = true }
    }
}

private struct Full: View {
    @ObservedObject var c: Carrier

    var body: some View {
        VStack(spacing: 0) {
            Strip(c: c).frame(height: 32)
            Screen(c: c).frame(maxHeight: .infinity)
            Footer(c: c).frame(height: 60)
        }
    }
}

/// Wordmark on the left. Status words on the right, only while they have something to say.
private struct Strip: View {
    @ObservedObject var c: Carrier

    var body: some View {
        HStack(spacing: 16) {
            Word(text: "Post", font: Theme.din(15), tracking: 3, color: Theme.text)
            Spacer()
            if c.earlyToday > 0 {
                Word(text: "Early \(c.earlyToday)", font: Theme.mono(11), tracking: 1, color: Theme.alarm)
                    .help("Rounds you fetched before their time today.")
            }
            if let e = c.error {
                Word(text: "Error", font: Theme.mono(11), tracking: 1, color: Theme.alarm).help(e)
            }
        }
        .padding(.leading, 80)
        .padding(.trailing, 20)
    }
}

private struct Screen: View {
    @ObservedObject var c: Carrier

    var body: some View {
        switch c.phase {
        case .starting:
            Color.clear
        case .needClient:
            Message(head: "Add a client file", sentence: "Save your Google OAuth client as ~/.config/post/client.json, then reopen Post.")
        case .needSignIn:
            VStack(spacing: 18) {
                Message(head: "Sign in", sentence: "Post needs Gmail access to list and trash mail.")
                WordButton(title: "Sign in", signal: true) { c.signIn() }
            }
        case .signingIn:
            Message(head: "Finish in your browser", sentence: "Post waits five minutes for Google's consent screen.")
        case .ready where c.rows.isEmpty:
            Message(head: "Next delivery \(clock(c.next))", sentence: "Close Gmail. Mail arrives every \(c.saved.every) minutes.")
        case .ready:
            Rows(c: c)
        }
    }
}

/// One uppercase line and one sentence under it.
private struct Message: View {
    let head: String
    let sentence: String

    var body: some View {
        VStack(spacing: 10) {
            Word(text: head, font: Theme.mono(15), tracking: 2, color: Theme.text)
            Text(sentence).font(Theme.sans(13)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
    }
}

private struct Rows: View {
    @ObservedObject var c: Carrier
    @State private var hover: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Delivered \(clock(c.delivered))").font(Theme.sans(17, .bold)).foregroundStyle(Theme.text)
                Meter(done: c.done, total: c.done + c.rows.count)
                Spacer()
                Word(text: "\(c.rows.count) left", font: Theme.mono(11), tracking: 1)
            }
            .padding(.horizontal, 20)
            .frame(height: 46)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(c.rows.enumerated()), id: \.element.id) { i, m in
                            Row(m: m, selected: i == c.sel, hovered: hover == m.id, act: { c.sel = i; c.act(i, $0) })
                                .onHover { hover = $0 ? m.id : (hover == m.id ? nil : hover) }
                                .id(m.id)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .onChange(of: c.sel) { _, i in
                    if c.rows.indices.contains(i) { proxy.scrollTo(c.rows[i].id) }
                }
            }
        }
    }
}

/// One lit segment per message handled this round.
private struct Meter: View {
    let done: Int
    let total: Int
    private let segments = 24

    var body: some View {
        let shown = min(total, segments)
        let lit = total == 0 ? 0 : (done * shown + total / 2) / total
        HStack(spacing: 2) {
            ForEach(0..<shown, id: \.self) { i in
                Rectangle().fill(i < lit ? Theme.accentFill : Theme.unlit).frame(width: 3, height: 10)
            }
        }
        .accessibilityLabel("\(done) of \(total) handled")
    }
}

/// Sender, subject, time. Hovered or selected rows trade the time for KEEP and
/// TRASH. A click anywhere else opens the thread in Gmail.
private struct Row: View {
    let m: Mail
    let selected: Bool
    let hovered: Bool
    let act: (Act) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(m.from).font(Theme.sans(14)).foregroundStyle(Theme.text).lineLimit(1)
                .frame(width: 170, alignment: .leading)
            Text(m.subject.isEmpty ? "(no subject)" : m.subject).font(Theme.sans(14)).foregroundStyle(Theme.dim).lineLimit(1)
            Spacer(minLength: 12)
            if selected || hovered {
                HStack(spacing: 14) {
                    WordButton(title: "Keep") { act(.keep) }
                    WordButton(title: "Trash") { act(.trash) }
                }
            } else {
                Text(when(m.at)).font(Theme.mono(11)).foregroundStyle(Theme.dim)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 32)
        .background(selected ? Theme.rowSel : hovered ? Theme.rowHi : .clear)
        .overlay(alignment: .bottom) { Theme.rowLine.frame(height: 1).padding(.horizontal, 20) }
        .contentShape(Rectangle())
        .onTapGesture { act(.open) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction(named: "Keep") { act(.keep) }
        .accessibilityAction(named: "Trash") { act(.trash) }
    }

    /// Today's mail shows its time; older mail its weekday.
    private func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? clock(d) : d.formatted(.dateTime.weekday(.abbreviated))
    }
}

private struct Footer: View {
    @ObservedObject var c: Carrier

    var body: some View {
        HStack(alignment: .top) {
            Printed(label: "Every min") {
                HStack(spacing: 16) {
                    ForEach(Schedule.choices, id: \.self) { n in
                        Word(text: "\(n)", font: Theme.din(12), color: n == c.saved.every ? Theme.text : Theme.dim)
                            .frame(height: 24)
                            .contentShape(Rectangle())
                            .onTapGesture { c.setEvery(n) }
                            .accessibilityAddTraits(n == c.saved.every ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
            Spacer(minLength: 12)
            if c.phase == .ready && !c.rows.isEmpty {
                ViewThatFits {
                    Word(text: "↵ Open   D Trash   Space Keep", font: Theme.mono(10.5), tracking: 0.6, color: Theme.faint)
                        .frame(height: 24)
                    Color.clear.frame(width: 0, height: 0)
                }
                Spacer(minLength: 12)
            }
            VStack(alignment: .trailing, spacing: 6) {
                WordButton(title: "Fetch now", enabled: c.phase == .ready) { c.fetchNow() }
                    .help("Pull the next round early. Post counts each one.")
                Word(text: "⌘R", font: Theme.din(10)).frame(height: 14)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) { Theme.rowLine.frame(height: 1) }
    }
}
