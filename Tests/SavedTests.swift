import XCTest
@testable import Post

final class SavedTests: XCTestCase {
    /// A state file from before `seen` existed still loads, so an update keeps the schedule.
    func testOldStateFileStillLoads() throws {
        let old = #"{"last": 1795890457, "every": 90, "early_day": "2026-11-28", "early": 2}"#
        let s = try JSONDecoder().decode(Saved.self, from: Data(old.utf8))
        XCTAssertEqual(s.every, 90)
        XCTAssertNil(s.seen)
        XCTAssertNil(s.rows)
    }

    func testRowsRoundTrip() throws {
        let m = Mail(id: "a", thread: "t", from: "Jane", subject: "Hi", at: Date(timeIntervalSince1970: 1_795_890_000))
        let s = Saved(last: 1, every: 60, early_day: "", early: 0, seen: ["a"], rows: [m])
        let back = try JSONDecoder().decode(Saved.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.rows, [m])
    }
}
