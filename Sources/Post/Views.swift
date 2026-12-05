import AppKit
import SwiftUI
import WebKit

// The window is the screen: the round as a list, one message in the reader, or
// a reply. Between rounds Post shows only the floating button.

struct RootView: View {
    @ObservedObject var c: Carrier

    var body: some View {
        VStack(spacing: 0) {
            Top(c: c).frame(height: 38)
            if c.mode == .reply, let d = c.reply {
                Composer(c: c, d: d, isReply: true)
            } else {
                Screen(c: c).frame(maxHeight: .infinity)
                Footer(c: c)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .ignoresSafeArea()
    }
}

/// The New mail window.
struct ComposeView: View {
    @ObservedObject var c: Carrier

    var body: some View {
        Composer(c: c, d: c.compose, isReply: false)
            .padding(.top, 34)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.paper)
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

/// Today's mail shows its time; older mail its weekday too.
private func when(_ d: Date) -> String {
    Calendar.current.isDateInToday(d) ? clock(d) : "\(d.formatted(.dateTime.weekday(.abbreviated))) \(clock(d))"
}

/// The posthorn in a ring that fills as the next round nears. Click to open Post, drag to move it.
/// On hover a pen disc slides out on the side with room. Click it to write new mail.
struct FloatButton: View {
    @ObservedObject var c: Carrier
    let panel: NSPanel
    @State private var grab: (mouse: NSPoint, origin: NSPoint)?

    /// The Bundespost posthorn, drawn from its SVG so it stays sharp at any size.
    static let horn: NSImage? = {
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/posthorn.svg").standardized
        return NSImage(contentsOf: Bundle.main.url(forResource: "posthorn", withExtension: "svg") ?? dev)
    }()

    /// Flush with the screen's right edge, so only the left side is rounded.
    static let tab = UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 9)

    var body: some View {
        VStack(spacing: 6) {
            if c.pen { pen }
            horn
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// The posthorn, with the next round's progress climbing the tab's inner edge.
    private var horn: some View {
        TimelineView(.periodic(from: .now, by: 30)) { t in
            let every = Double(c.saved.every * 60)
            let gone = c.error == nil ? min(max(1 - c.next.timeIntervalSince(t.date) / every, 0), 1) : 1
            let bar = 28.0
            ZStack {
                Self.tab.fill(Theme.postYellow)
                Capsule().fill(Theme.postBlack.opacity(0.18)).frame(width: 2.5, height: bar).position(x: 4.5, y: 22)
                Capsule().fill(c.error == nil ? Theme.postBlack : Theme.postRed)
                    .frame(width: 2.5, height: max(2.5, bar * gone))
                    .position(x: 4.5, y: 22 + bar / 2 - max(2.5, bar * gone) / 2)
                if let h = Self.horn {
                    Image(nsImage: h).resizable().scaledToFit().frame(width: 17).position(x: 19, y: 22)
                }
            }
        }
        .frame(width: Keeper.button.width, height: Keeper.button.height)
        .contentShape(Self.tab)
        .gesture(
            // Slides along the right edge of whichever screen the pointer is on, in screen coordinates
            // because the panel moves under the gesture's own frame. The top keeps room for the pen tab.
            DragGesture(minimumDistance: 3)
                .onChanged { _ in
                    let mouse = NSEvent.mouseLocation
                    let g = grab ?? (mouse, panel.frame.origin)
                    grab = g
                    guard let s = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? panel.screen)?.visibleFrame else { return }
                    let y = min(max(g.origin.y + mouse.y - g.mouse.y, s.minY), s.maxY - Keeper.button.height - Keeper.penRoom)
                    panel.setFrameOrigin(NSPoint(x: s.maxX - panel.frame.width, y: y))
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

    private var pen: some View {
        Image(systemName: "pencil")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.postBlack)
            .padding(.leading, 2)
            .frame(width: Keeper.button.width, height: Keeper.penRoom - 6)
            .background(Self.tab.fill(Theme.postYellow))
            .contentShape(Self.tab)
            .onTapGesture { c.newMail() }
            .help("New mail")
            .accessibilityElement()
            .accessibilityLabel("New mail")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { c.newMail() }
    }
}

/// What the round is, or where in it you are. Notices and errors on the right while they have something to say.
private struct Top: View {
    @ObservedObject var c: Carrier

    var body: some View {
        HStack(spacing: 16) {
            if c.mode == .list && c.phase == .ready && !c.rows.isEmpty {
                Text("Delivered \(clock(c.delivered))").font(Theme.sans(13, .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
            }
            Spacer()
            if let n = c.notice {
                Text(n).foregroundStyle(Theme.alarm)
            }
            if let e = c.error {
                Text("Error").foregroundStyle(Theme.alarm).help(e)
            }
            if c.mode == .list && c.earlyToday > 0 {
                Text("Early \(c.earlyToday)").foregroundStyle(Theme.alarm).help("Rounds you fetched before their time today.")
            }
            if c.phase == .ready && !c.rows.isEmpty {
                Text(c.mode == .list ? "\(c.rows.count) left" : "\(c.sel + 1) of \(c.rows.count)").foregroundStyle(Theme.pencil).monospacedDigit()
            }
        }
        .font(Theme.sans(13))
        .lineLimit(1)
        .padding(.leading, 86)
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
                Message(head: "Sign in", sentence: "Post needs Gmail access to read, send and trash mail.")
                Key(title: "Sign in") { c.signIn() }
            }
        case .signingIn:
            Message(head: "Finish in your browser", sentence: "Post waits five minutes for Google's consent screen.")
        case .ready where c.rows.isEmpty:
            Message(head: "Next delivery \(clock(c.next))", sentence: "Close Gmail. Mail arrives every \(c.saved.every) minutes.")
        case .ready where c.mode == .read:
            Reader(c: c)
        case .ready:
            Rows(c: c)
        }
    }
}

/// One line and one sentence under it.
private struct Message: View {
    let head: String
    let sentence: String

    var body: some View {
        VStack(spacing: 8) {
            Text(head).font(Theme.sans(15, .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
            Text(sentence).font(Theme.sans(13)).foregroundStyle(Theme.pencil).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
    }
}

private struct Rows: View {
    @ObservedObject var c: Carrier
    @State private var hover: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(c.rows.enumerated()), id: \.element.id) { i, m in
                        Row(m: m, selected: i == c.sel, hovered: hover == m.id)
                            .onHover { hover = $0 ? m.id : (hover == m.id ? nil : hover) }
                            .onTapGesture {
                                c.sel = i
                                c.read()
                            }
                            .accessibilityAction(named: "Keep") { c.act(i, .keep) }
                            .accessibilityAction(named: "Trash") { c.act(i, .trash) }
                            .accessibilityAction(named: "Open in Gmail") { c.act(i, .open) }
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

/// Sender, subject, time. A click reads it.
private struct Row: View {
    let m: Mail
    let selected: Bool
    let hovered: Bool

    var body: some View {
        HStack(spacing: 14) {
            Text(m.from).font(Theme.sans(13, .medium)).foregroundStyle(Theme.ink)
                .frame(width: 160, alignment: .leading)
            Text(m.subject.isEmpty ? "(no subject)" : m.subject).font(Theme.sans(13)).foregroundStyle(selected ? Theme.ink : Theme.pencil)
            Spacer(minLength: 0)
            Text(when(m.at)).font(Theme.sans(12)).foregroundStyle(Theme.pencil).monospacedDigit()
        }
        .lineLimit(1)
        .padding(.horizontal, 20)
        .frame(height: 36)
        .background(selected ? Theme.sel : hovered ? Theme.hover : .clear)
        .overlay(alignment: .bottom) { Theme.rule.frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Subject, sender, recipients, body. Nothing else.
private struct Reader: View {
    @ObservedObject var c: Carrier

    var body: some View {
        if let m = c.current {
            let l = c.letters[m.id]
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.subject.isEmpty ? "(no subject)" : m.subject)
                        .font(Theme.sans(20, .semibold)).foregroundStyle(Theme.ink).lineLimit(3)
                        .padding(.bottom, 10)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(m.from).font(Theme.sans(13, .medium)).foregroundStyle(Theme.ink)
                        if let a = l.flatMap({ addresses($0.from).first }), a.email != m.from {
                            Text(a.email).foregroundStyle(Theme.pencil)
                        }
                        Spacer(minLength: 8)
                        Text(when(m.at)).foregroundStyle(Theme.pencil).monospacedDigit()
                    }
                    if let l {
                        Text(recipients(l)).foregroundStyle(Theme.pencil)
                        if !l.attachments.isEmpty {
                            Text("Attachments open in Gmail: \(l.attachments.joined(separator: ", "))").foregroundStyle(Theme.pencil)
                        }
                    }
                }
                .font(Theme.sans(13))
                .lineLimit(2)
                .textSelection(.enabled)
                .padding(.horizontal, 28)
                .padding(.top, 4)
                .padding(.bottom, 14)
                Theme.rule.frame(height: 1).padding(.horizontal, 28)

                if let l {
                    if let t = l.text {
                        ScrollView {
                            Text(linked(t))
                                .font(Theme.sans(15))
                                .lineSpacing(5)
                                .foregroundStyle(Theme.ink)
                                .textSelection(.enabled)
                                .frame(maxWidth: 600, alignment: .leading)
                                .padding(.horizontal, 28)
                                .padding(.top, 16)
                                .padding(.bottom, 24)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if let h = l.html {
                        // HTML bodies carry an 8 pt margin of their own; 20 more lines them up with the header.
                        MailWeb(html: h).padding(.horizontal, 20).padding(.top, 6)
                    } else {
                        Message(head: "No text", sentence: "This message has nothing to read here. G opens it in Gmail.")
                            .frame(maxHeight: .infinity)
                    }
                } else {
                    Color.clear
                }
            }
        }
    }

    /// "To you, Marc Schröder   Cc Ana Ruiz"
    private func recipients(_ l: Letter) -> String {
        func names(_ h: String) -> String {
            addresses(h).map { a in
                a.email.caseInsensitiveCompare(c.email) == .orderedSame ? "you" : (a.name.isEmpty ? a.email : a.name)
            }.joined(separator: ", ")
        }
        let to = names(l.to)
        let cc = names(l.cc)
        return [to.isEmpty ? "" : "To \(to)", cc.isEmpty ? "" : "Cc \(cc)"].filter { !$0.isEmpty }.joined(separator: "   ")
    }

    /// Plain text with its URLs made clickable.
    private func linked(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: s, range: NSRange(s.startIndex..., in: s)) ?? [] {
            if let url = match.url, let r = Range(match.range, in: s), let ar = Range(r, in: a) {
                a[ar].link = url
            }
        }
        return a
    }
}

/// HTML mail in the one shared web view.
private struct MailWeb: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView { Mailroom.web }

    func updateNSView(_ w: WKWebView, context: Context) {
        guard Mailroom.shown != html else { return }
        Mailroom.shown = html
        w.loadHTMLString(html, baseURL: nil)
    }
}

/// One web view for HTML mail, made at launch, because the first one costs about a fifth of a second.
/// Scripts are off, remote content is blocked (tracking pixels included), and links open in the browser.
@MainActor
enum Mailroom {
    static var shown = ""
    private static let links = Links()

    static let web: WKWebView = {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: .zero, configuration: config)
        w.navigationDelegate = links
        return w
    }()

    static func warm() {
        _ = web
        Task {
            let rule = #"[{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}}]"#
            if let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "post.remote", encodedContentRuleList: rule) {
                web.configuration.userContentController.add(list)
            }
        }
    }

    /// The view only ever shows the HTML Post hands it. Clicked links go to the browser; forms,
    /// redirects and everything else that would leave the page are cancelled.
    private final class Links: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if action.navigationType == .linkActivated, let url = action.request.url {
                NSWorkspace.shared.open(url)
            }
            return action.request.url?.scheme == "about" ? .allow : .cancel
        }
    }
}

/// Every key the screen takes, printed as keycaps. The footer is the manual.
private struct Footer: View {
    @ObservedObject var c: Carrier

    var body: some View {
        HStack(spacing: 16) {
            if c.phase == .ready && !c.rows.isEmpty {
                if c.mode == .read {
                    Hint(key: "esc", label: "Back") { c.mode = .list }
                } else {
                    Hint(key: "↵", label: "Read") { c.read() }
                }
                Hint(key: "Space", label: "Keep") { c.act(c.sel, .keep) }
                Hint(key: "D", label: "Trash") { c.act(c.sel, .trash) }
                Hint(key: "G", label: "Gmail") { c.act(c.sel, .open) }
            }
            Spacer(minLength: 0)
            if c.mode == .read {
                Hint(key: "R", label: "Reply all", enabled: c.current.map { c.letters[$0.id] != nil } ?? false) { c.startReply() }
            } else if c.phase == .ready {
                ViewThatFits {
                    Hint(key: "⌘R", label: "Fetch now") { c.fetchNow() }
                        .help("Pull the next round early. Post counts each one.")
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
        .overlay(alignment: .top) { Theme.rule.frame(height: 1) }
    }
}
