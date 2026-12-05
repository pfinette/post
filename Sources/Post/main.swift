import AppKit
import Combine
import SwiftUI

// Post: Gmail delivered on a schedule. Between rounds the window gives way to
// a floating posthorn button. A round lists sender and subject; each message
// is read, replied to, trashed, opened in Gmail, or kept unread.

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let carrier = Carrier()
    private var window: NSWindow!
    private var panel: NSPanel!
    private var composer: NSWindow!
    private var keeper: Keeper!
    private var watch: AnyCancellable?
    /// Bumped on every hover change, so a late tuck can tell it was overtaken.
    private var hoverTurn = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // POST_APPEARANCE=dark|light pins the appearance, for screenshots.
        switch ProcessInfo.processInfo.environment["POST_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        installMenu()
        Mailroom.warm()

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
        window.backgroundColor = Theme.paperNS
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
        let button = HoverHost(rootView: FloatButton(c: carrier, panel: panel))
        button.sizingOptions = []
        button.hover = { [weak self] in self?.hover($0) }
        panel.contentView = button

        composer = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 460, height: 420)),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        composer.title = "New mail"
        composer.titleVisibility = .hidden
        composer.titlebarAppearsTransparent = true
        composer.isMovableByWindowBackground = true
        composer.backgroundColor = Theme.paperNS
        composer.contentMinSize = NSSize(width: 380, height: 300)
        composer.isReleasedWhenClosed = false
        composer.delegate = self
        composer.collectionBehavior = .moveToActiveSpace
        let draft = NSHostingView(rootView: ComposeView(c: carrier))
        draft.sizingOptions = []
        composer.contentView = draft

        keeper = Keeper(window: window, panel: panel)
        keeper.place()
        // The sink runs before the change lands, so read it next turn.
        watch = carrier.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.keeper.apply(small: self.carrier.small, activate: self.carrier.peek)
                self.syncComposer()
            }
        }
        keeper.apply(small: carrier.small, activate: true)
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.carrier.peek = false }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let k = Press(code: e.keyCode, chars: e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags, repeats: e.isARepeat)
            return MainActor.assumeIsolated { self?.key(k) == true } ? nil : e
        }
    }

    /// Closing the main window keeps what is left of the round, unread in the inbox, and goes back to the button.
    /// Before Post is signed in there is no button, so closing quits. A draft with text asks for a second try.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === composer {
            carrier.discard(carrier.compose)
            return false
        }
        guard carrier.phase == .ready else {
            NSApp.terminate(nil)
            return false
        }
        if let d = carrier.reply, !d.mayDiscard() { return false }
        carrier.keepAll()
        carrier.peek = false
        return false
    }

    /// A Dock click opens the full window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        carrier.peek = true
        return true
    }

    /// New mail opens under the button, or in the middle of the screen when the button is hidden.
    private func syncComposer() {
        if carrier.composing == composer.isVisible { return }
        guard carrier.composing else { return composer.orderOut(nil) }
        if panel.isVisible, let s = (panel.screen ?? NSScreen.main)?.visibleFrame {
            let size = composer.frame.size
            let x = min(max(panel.frame.minX, s.minX + 8), s.maxX - size.width - 8)
            let y = max(panel.frame.minY - 8 - size.height, s.minY + 8)
            composer.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            composer.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        composer.makeKeyAndOrderFront(nil)
    }

    /// The pen disc slides out on hover, on the side with room, and tucks away a moment after the mouse leaves.
    private func hover(_ inside: Bool) {
        hoverTurn += 1
        if inside {
            guard carrier.pen == nil, carrier.phase == .ready else { return }
            let f = panel.frame
            let room = (panel.screen ?? NSScreen.main)?.visibleFrame.maxX ?? .greatestFiniteMagnitude
            let side: HorizontalEdge = f.maxX + 36 <= room ? .trailing : .leading
            carrier.pen = side
            panel.setFrame(NSRect(x: side == .trailing ? f.minX : f.minX - 36, y: f.minY, width: 76, height: 40), display: true)
        } else {
            let turn = hoverTurn
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.hoverTurn == turn, let side = self.carrier.pen else { return }
                    let f = self.panel.frame
                    self.carrier.pen = nil
                    self.panel.setFrame(NSRect(x: side == .trailing ? f.minX : f.maxX - 40, y: f.minY, width: 40, height: 40), display: true)
                }
            }
        }
    }

    private struct Press: Sendable {
        let code: UInt16
        let chars: String
        let flags: NSEvent.ModifierFlags
        let repeats: Bool
    }

    /// The draft that has the keyboard, if any.
    private var draft: Draft? {
        if NSApp.keyWindow === composer { return carrier.compose }
        if NSApp.keyWindow === window, carrier.mode == .reply { return carrier.reply }
        return nil
    }

    /// In a draft only esc, ⌘↵ and the three marks are Post's; every other key is typing.
    /// Elsewhere the triage keys. Moves repeat while held; actions don't, so a held ↵ reads one message, not twenty.
    private func key(_ e: Press) -> Bool {
        let c = carrier
        let cmd = e.flags.contains(.command)
        if let d = draft {
            switch (e.code, e.chars, cmd) {
            case (53, _, _): c.discard(d)
            case (36, _, true), (76, _, true): c.send(d)
            case (_, "b", true): d.format(.bold)
            case (_, "i", true): d.format(.italic)
            case (_, "k", true): d.format(.link)
            default: return false
            }
            return true
        }
        guard NSApp.keyWindow === window, c.phase == .ready, !c.rows.isEmpty,
              e.flags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch (e.code, e.chars) {
        case (125, _), (_, "j"): c.move(1)
        case (126, _), (_, "k"): c.move(-1)
        case _ where e.repeats: return false
        case (53, _) where c.mode == .read: c.mode = .list
        case (36, _) where c.mode == .list, (76, _) where c.mode == .list: c.read()
        case (_, "r") where c.mode == .read: c.startReply()
        case (_, "g"): c.act(c.sel, .open)
        case (49, _): c.act(c.sel, .keep)
        case (51, _), (117, _), (_, "d"): c.act(c.sel, .trash)
        default: return false
        }
        return true
    }

    private func installMenu() {
        let bar = NSMenu()
        let app = NSMenu()
        let every = NSMenu()
        for n in Schedule.choices {
            let item = every.addItem(withTitle: "\(n) Minutes", action: #selector(setEvery(_:)), keyEquivalent: "")
            item.target = self
            item.tag = n
        }
        app.addItem(withTitle: "Deliver Every", action: nil, keyEquivalent: "").submenu = every
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Post", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Post", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Mail", action: #selector(newMail), keyEquivalent: "n").target = self
        file.addItem(withTitle: "Fetch Now", action: #selector(fetchNow), keyEquivalent: "r").target = self
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // Text fields need these for undo, copy and paste to work from the keyboard.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for menu in [app, file, edit] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(setEvery(_:)) { item.state = item.tag == carrier.saved.every ? .on : .off }
        return true
    }

    @objc private func setEvery(_ item: NSMenuItem) { carrier.setEvery(item.tag) }
    @objc private func fetchNow() { carrier.fetchNow() }
    @objc private func newMail() { carrier.newMail() }
}

/// A hosting view that reports the mouse entering and leaving, even in a panel that never takes focus.
final class HoverHost<Content: View>: NSHostingView<Content> {
    var hover: ((Bool) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.userInfo?["post"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: ["post": true]))
    }

    override func mouseEntered(with e: NSEvent) {
        super.mouseEntered(with: e)
        if e.trackingArea?.userInfo?["post"] != nil { hover?(true) }
    }

    override func mouseExited(with e: NSEvent) {
        super.mouseExited(with: e)
        if e.trackingArea?.userInfo?["post"] != nil { hover?(false) }
    }
}

/// Swaps the full window and the button. Within a run each returns to where it last sat.
/// Every launch starts fresh: the window centered, the button below the Apple menu.
@MainActor
final class Keeper {
    static let big = NSSize(width: 560, height: 540)
    static let bigMin = NSSize(width: 440, height: 320)
    static let button = NSSize(width: 40, height: 40)

    private let window: NSWindow
    private let panel: NSPanel
    /// Nil until the first swap, so launch shows exactly one of the two.
    private var isSmall: Bool?

    init(window: NSWindow, panel: NSPanel) {
        self.window = window
        self.panel = panel
    }

    func place() {
        window.center()
        if let s = NSScreen.screens.first?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: s.minX + 12, y: s.maxY - Self.button.height - 12))
        }
    }

    func apply(small: Bool, activate: Bool) {
        guard small != isSmall else { return }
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
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
