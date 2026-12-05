import XCTest
@testable import Post

/// Sent mail in memory. Tests can make Gmail busy, drop the connection for a few reads, or break it for good.
private actor FakeSent: SentSource {
    var messages: [String: SentMessage] = [:]
    var order: [String] = []
    /// The history id is the number of messages sent so far.
    var history: Int { order.count }
    var expired = false
    var busyFor = 0
    var lostFor = 0
    var breakAfter: Int?
    private(set) var reads = 0

    func send(_ id: String, _ at: Date, _ headers: String...) {
        messages[id] = SentMessage(at: at, headers: headers)
        order.append(id)
    }

    func set(busyFor: Int = 0, lostFor: Int = 0, breakAfter: Int? = nil, expired: Bool = false) {
        self.busyFor = busyFor
        self.lostFor = lostFor
        self.breakAfter = breakAfter
        self.expired = expired
    }

    func historyNow() async throws -> String { String(history) }

    func sentPage(after: Date?, page: String?) async throws -> (ids: [String], next: String?) {
        let ids = order.reversed().filter { id in after.map { messages[id]!.at > $0 } ?? true }
        let start = Int(page ?? "0")!
        let end = min(start + 2, ids.count)
        return (Array(ids[start..<end]), end < ids.count ? String(end) : nil)
    }

    func sentMessage(_ id: String) async throws -> SentMessage? {
        if busyFor > 0 {
            busyFor -= 1
            throw Gmail.Status.busy(busyFor == 0 ? 7 : nil)
        }
        if lostFor > 0 {
            lostFor -= 1
            throw URLError(.timedOut)
        }
        if let b = breakAfter, reads >= b { throw URLError(.networkConnectionLost) }
        reads += 1
        return messages[id]
    }

    func sentSince(_ h: String, page: String?) async throws -> (ids: [String], next: String?, history: String) {
        if expired { throw SentError.historyExpired }
        return (Array(order.dropFirst(Int(h)!)), nil, String(history))
    }
}

private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
private func day(_ n: Double) -> Date { t0.addingTimeInterval(n * 86400) }

@MainActor
final class RecipientsTests: XCTestCase {
    private var file: URL!

    override func setUp() {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("post-\(UUID().uuidString)/recipients.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private func index(_ waits: Waits = Waits()) -> Recipients {
        Recipients(file: file, pace: 0, saveEvery: 2) { await waits.add($0) }
    }

    private func mailbox() async -> FakeSent {
        let g = FakeSent()
        await g.send("m1", day(0), "Jonas Weber <jonas@example.net>", "ana@example.com")
        await g.send("m2", day(1), "JONAS@example.net, \"Weber, Jonas\" <jonas@example.net>")
        await g.send("m3", day(2), "'Ana Ruiz' <ana@example.com>", "", "Me <me@example.org>")
        await g.send("m4", day(3), "jonas@example.net")
        return g
    }

    func testAddCountsEachAddressOncePerMessageAndKeepsTheNewestName() {
        var i = SentIndex()
        i.add(SentMessage(at: day(5), headers: ["Jonas Weber <jonas@example.net>, jonas@EXAMPLE.net", "=?UTF-8?B?Sm9uYXM=?= <ana@example.com>"]))
        i.add(SentMessage(at: day(1), headers: ["J. Weber <jonas@example.net>", "Ana <ana@example.com>"]))
        XCTAssertEqual(i.people["jonas@example.net"], Sent(name: "Jonas Weber", sends: 2, last: day(5)))
        XCTAssertEqual(i.people["ana@example.com"], Sent(name: "Ana", sends: 2, last: day(5)))
        XCTAssertEqual(i.newest, day(5))
    }

    func testFullScanThenHistoryAddsOnlyNewSends() async throws {
        let g = await mailbox()
        let r = index()
        try await r.sync(g)
        XCTAssertEqual(r.index.people["jonas@example.net"]?.sends, 3)
        XCTAssertEqual(r.index.people["jonas@example.net"]?.name, "Weber, Jonas")
        XCTAssertEqual(r.index.people["ana@example.com"], Sent(name: "Ana Ruiz", sends: 2, last: day(2)))
        XCTAssertEqual(r.index.history, "4")
        XCTAssertNil(r.index.scan)

        await g.send("m5", day(4), "Ana Ruiz <ana@example.com>")
        let before = await g.reads
        try await r.sync(g)
        let after = await g.reads
        XCTAssertEqual(after - before, 1, "an incremental sync reads only the new message")
        XCTAssertEqual(r.index.people["ana@example.com"]?.sends, 3)
        XCTAssertEqual(r.index.history, "5")
    }

    func testRateLimitWaitsAsGmailAsksAndCarriesOn() async throws {
        let g = await mailbox()
        await g.set(busyFor: 3)
        let waits = Waits()
        try await index(waits).sync(g)
        let w = await waits.all
        XCTAssertEqual(w, [1, 2, 7], "backs off, then honors Retry-After")
    }

    func testANetworkDropWaitsAndCarriesOn() async throws {
        let g = await mailbox()
        await g.set(lostFor: 2)
        let waits = Waits()
        let r = index(waits)
        try await r.sync(g)
        let w = await waits.all
        XCTAssertEqual(w, [1, 2], "backs off instead of stopping the scan")
        XCTAssertEqual(r.index.people["jonas@example.net"]?.sends, 3)
    }

    func testAnInterruptedScanResumesFromItsCheckpointWithoutCountingTwice() async throws {
        let g = await mailbox()
        await g.set(breakAfter: 3)
        do {
            try await index().sync(g)
            XCTFail("the scan should stop when the connection breaks")
        } catch {}
        let saved = try JSONDecoder().decode(SentIndex.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.scan?.pending.count, 2, "checkpoint after every second read")

        await g.set()
        let r = index()
        try await r.sync(g)
        XCTAssertEqual(r.index.people["jonas@example.net"]?.sends, 3)
        XCTAssertEqual(r.index.people["ana@example.com"]?.sends, 2)
        let reads = await g.reads
        XCTAssertEqual(reads, 5, "three reads, then the two the checkpoint left")
    }

    func testExpiredHistorySearchesAfterTheNewestMessage() async throws {
        let g = await mailbox()
        let r = index()
        try await r.sync(g)
        await g.send("m5", day(9), "ana@example.com")
        await g.set(expired: true)
        try await r.sync(g)
        XCTAssertEqual(r.index.people["ana@example.com"]?.sends, 3)
        XCTAssertEqual(r.index.people["jonas@example.net"]?.sends, 3)
        XCTAssertEqual(r.index.history, "5")
    }

    func testIndexPersistsAcrossLaunches() async throws {
        let r = index()
        try await r.sync(await mailbox())
        let again = index()
        XCTAssertEqual(again.index, r.index)
        let mode = try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700, "the folder is owner-only")
    }

    func testFrecencyWeighsSendsAndRecency() {
        let now = day(400)
        let often = Sent(name: "", sends: 40, last: day(370))
        let once = Sent(name: "", sends: 1, last: day(399))
        let old = Sent(name: "", sends: 300, last: day(0))
        XCTAssertGreaterThan(frecency(often, now: now), frecency(once, now: now))
        XCTAssertGreaterThan(frecency(once, now: now), frecency(old, now: now))
    }

    func testSuggestionsMergeContactsAndSentMailBestFirstWithoutMe() {
        let contacts = [
            Person(name: "Lena Hoffmann", email: "lena.hoffmann@example.edu"),
            Person(name: "Lena Park", email: "Lena@ParkStudio.example"),
        ]
        let sent = [
            "lena@parkstudio.example": Sent(name: "L. Park", sends: 12, last: day(395)),
            "lena.vogel@example.com": Sent(name: "Lena Vogel", sends: 1, last: day(0)),
            "jonas@example.net": Sent(name: "Jonas Weber", sends: 30, last: day(398)),
            "lena@example.org": Sent(name: "Lena Me", sends: 99, last: day(400)),
        ]
        let all = everyone(contacts: contacts, sent: sent, skip: ["lena@example.org"], now: day(400))
        XCTAssertEqual(suggest(all, "lena").map(\.email), ["Lena@ParkStudio.example", "lena.hoffmann@example.edu", "lena.vogel@example.com"])
        XCTAssertEqual(suggest(all, "lena").first?.name, "Lena Park", "the contact's name wins")
        XCTAssertEqual(suggest(all, "jo").map(\.name), ["Jonas Weber"], "found though not in Contacts")
    }
}

private actor Waits {
    var all: [TimeInterval] = []
    func add(_ t: TimeInterval) { all.append(t) }
}
