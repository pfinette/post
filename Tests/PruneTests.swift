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

    private func mail(_ ids: String...) -> [Mail] {
        ids.map { Mail(id: $0, thread: $0, from: "", subject: "", at: Date()) }
    }

    func testNewRoundKeepsTheSelectionOnItsMail() {
        let (merged, sel) = merge(rows, sel: 1, fresh: mail("x", "y", "c"))
        XCTAssertEqual(merged.map(\.id), ["x", "y", "a", "b", "c", "d"])
        XCTAssertEqual(merged[sel].id, "b")
    }

    func testFirstRoundSelectsTheTop() {
        let (merged, sel) = merge([], sel: 3, fresh: mail("x", "y"))
        XCTAssertEqual(merged.map(\.id), ["x", "y"])
        XCTAssertEqual(sel, 0)
    }

    func testRestoredMailKeepsTheSelectionOnItsMail() {
        let (back, sel) = restore(mail("a", "c", "d"), sel: 1, mail: mail("b")[0], at: 1)
        XCTAssertEqual(back.map(\.id), ["a", "b", "c", "d"])
        XCTAssertEqual(back[sel].id, "c")
        XCTAssertEqual(restore(mail("a"), sel: 0, mail: mail("b")[0], at: 5).1, 0)
    }
}
