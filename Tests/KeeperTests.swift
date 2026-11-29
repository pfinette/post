import AppKit
import XCTest
@testable import Post

@MainActor
final class KeeperTests: XCTestCase {
    func testEachSizeReturnsToItsOwnSpot() {
        let prefix = "test-\(UUID().uuidString)."
        defer { ["bigFrame", "smallOrigin"].forEach { UserDefaults.standard.removeObject(forKey: prefix + $0) } }
        let screen = NSScreen.main!.visibleFrame
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        let big = NSRect(x: screen.minX + 100, y: screen.minY + 100, width: 560, height: 520)
        w.setFrame(big, display: false)
        let k = Keeper(window: w, prefix: prefix)

        // Shrinking keeps the top-left corner and floats.
        k.apply(small: true)
        XCTAssertEqual(w.frame.size, Keeper.small)
        XCTAssertEqual(w.frame.maxY, big.maxY)
        XCTAssertEqual(w.level, .floating)

        // The user tucks the strip into a corner.
        let corner = NSPoint(x: screen.maxX - Keeper.small.width, y: screen.maxY - Keeper.small.height)
        w.setFrameOrigin(corner)

        k.apply(small: false)
        XCTAssertEqual(w.frame, big)
        XCTAssertEqual(w.level, .normal)
        XCTAssertTrue(w.styleMask.contains(.resizable))

        k.apply(small: true)
        XCTAssertEqual(w.frame.origin, corner)
    }
}
