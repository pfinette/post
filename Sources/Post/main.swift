import AppKit
import Combine
import SwiftUI

// Post: Gmail delivered on a schedule. Between rounds the window gives way to
// a floating posthorn button. A round lists sender and subject; each message
// is trashed, opened in Gmail, or kept unread.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let carrier = Carrier()
    private var window: NSWindow!
    private var panel: NSPanel!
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
            // No minimize: the button is Post's minimized state, and a minimized window would hide a round.
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Post"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.screenNS
        window.contentMinSize = Keeper.bigMin
        window.delegate = self
        // A round that lands while you're on another Space opens on the one you're looking at.
        window.collectionBehavior = .moveToActiveSpace
        let host = NSHostingView(rootView: RootView(c: carrier))
        host.sizingOptions = []
        window.contentView = host

        // The button: borderless, never focused, above other windows on every Space.
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Keeper.button), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        let button = NSHostingView(rootView: FloatButton(c: carrier, panel: panel))
        button.sizingOptions = []
        panel.contentView = button

        keeper = Keeper(window: window, panel: panel, prefix: carrier.demo ? "demo." : "")
        keeper.restore()
        // Swap whenever the round empties or fills. The sink runs before the change lands, so read it next turn.
        watch = carrier.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self.map { $0.keeper.apply(small: $0.carrier.small, activate: $0.carrier.peek) } }
        }
        keeper.apply(small: carrier.small, activate: true)
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.carrier.peek = false }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let k = Key(code: e.keyCode, chars: e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags, repeats: e.isARepeat)
            return MainActor.assumeIsolated { self?.key(k) == true } ? nil : e
        }
    }

    /// Closing keeps what is left of the round, unread in the inbox, and goes back to the button.
    /// Before Post is signed in there is no button, so closing quits.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard carrier.phase == .ready else {
            NSApp.terminate(nil)
            return false
        }
        carrier.keepAll()
        carrier.peek = false
        return false
    }

    /// A Dock click opens the full window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        carrier.peek = true
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { keeper.save() }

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

/// Swaps the full window and the button. Each returns to where it last sat, across restarts.
@MainActor
final class Keeper {
    static let big = NSSize(width: 560, height: 520)
    static let bigMin = NSSize(width: 440, height: 320)
    static let button = NSSize(width: 40, height: 40)

    private let window: NSWindow
    private let panel: NSPanel
    private let bigKey: String
    private let buttonKey: String
    /// Nil until the first swap, so launch shows exactly one of the two.
    private var isSmall: Bool?

    init(window: NSWindow, panel: NSPanel, prefix: String) {
        self.window = window
        self.panel = panel
        bigKey = prefix + "bigFrame"
        buttonKey = prefix + "buttonOrigin"
    }

    func restore() {
        if let f = saved(bigKey).map(NSRectFromString), onScreen(f) {
            window.setFrame(f, display: false)
        } else {
            window.center()
        }
        if let o = saved(buttonKey).map(NSPointFromString), onScreen(NSRect(origin: o, size: Self.button)) {
            panel.setFrameOrigin(o)
        } else if let s = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: s.maxX - Self.button.width - 16, y: s.maxY - Self.button.height - 16))
        }
    }

    func apply(small: Bool, activate: Bool) {
        guard small != isSmall else { return }
        if isSmall != nil { save() }
        isSmall = small
        if small {
            window.orderOut(nil)
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
            if activate {
                // The button never takes focus, so a click on it doesn't count as asking. Force it.
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            } else {
                // Mail landed. Show it without taking focus, so typing elsewhere can't trigger triage keys.
                window.orderFrontRegardless()
            }
        }
    }

    /// Remember where whichever one is showing sits now.
    func save() {
        let d = UserDefaults.standard
        if window.isVisible { d.set(NSStringFromRect(window.frame), forKey: bigKey) }
        if panel.isVisible { d.set(NSStringFromPoint(panel.frame.origin), forKey: buttonKey) }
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
