import AppKit
import Combine
import SwiftUI

// Post: Gmail delivered on a schedule. Between rounds the window shrinks to a
// floating strip with the next delivery time. A round lists sender and
// subject; each message is trashed, opened in Gmail, or kept unread.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let carrier = Carrier()
    private var window: NSWindow!
    private var keeper: Keeper!
    private var watch: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // POST_APPEARANCE=dark|light pins the appearance, for screenshots.
        switch ProcessInfo.processInfo.environment["POST_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        installMenu()

        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Keeper.big),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Post"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.screenNS
        window.contentMinSize = Keeper.bigMin
        let host = NSHostingView(rootView: RootView(c: carrier))
        host.sizingOptions = []
        window.contentView = host
        keeper = Keeper(window: window, prefix: carrier.demo ? "demo." : "")
        keeper.restoreBig()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()

        // Resize whenever the round empties or fills. The sink runs before the change lands, so read it next turn.
        watch = carrier.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self.map { $0.keeper.apply(small: $0.carrier.small) } }
        }
        keeper.apply(small: carrier.small)
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.carrier.peek = false }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let k = Key(code: e.keyCode, chars: e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags, repeats: e.isARepeat)
            return MainActor.assumeIsolated { self?.key(k) == true } ? nil : e
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Triage keys. Moves repeat while held; actions don't, so a held ↵ opens one tab, not twenty.
    private struct Key: Sendable {
        let code: UInt16
        let chars: String
        let flags: NSEvent.ModifierFlags
        let repeats: Bool
    }

    private func key(_ e: Key) -> Bool {
        guard carrier.phase == .ready, !carrier.rows.isEmpty,
              e.flags.isDisjoint(with: [.command, .control, .option]) else { return false }
        let c = carrier
        switch (e.code, e.chars) {
        case (125, _), (_, "j"): c.move(1)
        case (126, _), (_, "k"): c.move(-1)
        case _ where e.repeats: return false
        case (36, _), (76, _): c.act(c.sel, .open)
        case (49, _): c.act(c.sel, .keep)
        case (51, _), (117, _), (_, "d"): c.act(c.sel, .trash)
        default: return false
        }
        return true
    }

    private func installMenu() {
        let bar = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Hide Post", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Post", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Fetch Now", action: #selector(fetchNow), keyEquivalent: "r").target = self
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for menu in [app, file] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
    }

    @objc private func fetchNow() { carrier.fetchNow() }
}

/// Moves the window between its two sizes. Each size returns to where it last sat, across restarts.
@MainActor
final class Keeper {
    static let big = NSSize(width: 560, height: 520)
    static let bigMin = NSSize(width: 440, height: 320)
    static let small = NSSize(width: 196, height: 32)

    private let window: NSWindow
    private let bigKey: String
    private let smallKey: String
    private var isSmall = false

    init(window: NSWindow, prefix: String) {
        self.window = window
        bigKey = prefix + "bigFrame"
        smallKey = prefix + "smallOrigin"
    }

    func restoreBig() {
        if let f = saved(bigKey).map(NSRectFromString), onScreen(f) {
            window.setFrame(f, display: false)
        } else {
            window.center()
        }
    }

    func apply(small: Bool) {
        guard small != isSmall else { return }
        isSmall = small
        let d = UserDefaults.standard
        let f = window.frame
        if small {
            d.set(NSStringFromRect(f), forKey: bigKey)
            window.styleMask.remove(.resizable)
            window.contentMinSize = Self.small
            var origin = saved(smallKey).map(NSPointFromString) ?? NSPoint(x: f.minX, y: f.maxY - Self.small.height)
            if !onScreen(NSRect(origin: origin, size: Self.small)) { origin = NSPoint(x: f.minX, y: f.maxY - Self.small.height) }
            window.setFrame(NSRect(origin: origin, size: Self.small), display: true)
            // Floats so it stays in sight in its corner. It never takes focus, so typing elsewhere can't trigger triage keys.
            window.level = .floating
        } else {
            d.set(NSStringFromPoint(f.origin), forKey: smallKey)
            window.level = .normal
            window.styleMask.insert(.resizable)
            window.contentMinSize = Self.bigMin
            var big = saved(bigKey).map(NSRectFromString) ?? NSRect(x: f.minX, y: f.maxY - Self.big.height, width: Self.big.width, height: Self.big.height)
            if !onScreen(big) { big.origin = NSPoint(x: f.minX, y: f.maxY - big.height) }
            window.setFrame(big, display: true)
        }
    }

    private func saved(_ key: String) -> String? { UserDefaults.standard.string(forKey: key) }

    private func onScreen(_ r: NSRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersects(r) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
