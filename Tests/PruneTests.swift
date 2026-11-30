import XCTest
@testable import Post

final class PruneTests: XCTestCase {
    private let rows = ["a", "b", "c", "d"].map { Mail(id: $0, thread: $0, from: "", subject: "", at: Date()) }

    func testSelectionFollowsItsMail() {
        let (kept, sel) = prune(rows, sel: 2, gone: ["a", "b"])
        XCTAssertEqual(kept.map(\.id), ["c", "d"])
        XCTAssertEqual(sel, 0)
    }

    func testSelectionClampsWhenItsMailIsGone() {
        let (kept, sel) = prune(rows, sel: 3, gone: ["d"])
        XCTAssertEqual(kept.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(sel, 2)
    }

    func testEverythingGone() {
        let (kept, sel) = prune(rows, sel: 1, gone: ["a", "b", "c", "d"])
        XCTAssertTrue(kept.isEmpty)
        XCTAssertEqual(sel, 0)
    }
}
