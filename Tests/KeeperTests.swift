import AppKit
import XCTest
@testable import Post

@MainActor
final class KeeperTests: XCTestCase {
    func testWindowAndButtonEachReturnToTheirSpot() {
        let prefix = "test-\(UUID().uuidString)."
        defer { ["bigFrame", "buttonOrigin"].forEach { UserDefaults.standard.removeObject(forKey: prefix + $0) } }
        let screen = NSScreen.main!.visibleFrame
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: Keeper.button), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let big = NSRect(x: screen.minX + 100, y: screen.minY + 100, width: 560, height: 520)
        w.setFrame(big, display: false)
        let k = Keeper(window: w, panel: p, prefix: prefix)

        // Launch with an empty round: only the button shows.
        k.apply(small: true, activate: false)
        XCTAssertFalse(w.isVisible)
        XCTAssertTrue(p.isVisible)

        // The user drags the button into a corner, then mail lands.
        let corner = NSPoint(x: screen.maxX - 56, y: screen.maxY - 56)
        p.setFrameOrigin(corner)
        k.apply(small: false, activate: false)
        XCTAssertTrue(w.isVisible)
        XCTAssertFalse(p.isVisible)
        XCTAssertEqual(w.frame, big)

        // The user moves the window, triages everything, and the button returns to its corner.
        let moved = big.offsetBy(dx: 40, dy: -30)
        w.setFrame(moved, display: false)
        k.apply(small: true, activate: false)
        XCTAssertEqual(p.frame.origin, corner)
        k.apply(small: false, activate: false)
        XCTAssertEqual(w.frame, moved)
    }
}
