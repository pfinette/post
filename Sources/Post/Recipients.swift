import Foundation

// Everyone Pascal has mailed, read from the To, Cc and Bcc headers of Gmail's Sent label.
// A one-time scan walks all of Sent. After that, Gmail's history adds new sends.
// The index lives in ~/.config/post/recipients.json, with the scan's checkpoint.

/// One address in the index.
struct Sent: Codable, Equatable, Sendable {
    /// The display name from the newest message that had one.
    var name: String
    var sends: Int
    var last: Date
}

struct SentIndex: Codable, Equatable, Sendable {
    /// A scan in progress. Gmail's history from `anchor` covers what is sent while it runs.
    struct Scan: Codable, Equatable, Sendable {
        var anchor: String
        /// Sent message ids still to read. The scan reads from the end.
        var pending: [String]
    }

    /// Keyed by the lowercased address.
    var people: [String: Sent] = [:]
    /// The history id the index is current to. Nil until the first scan finishes.
    var history: String?
    /// The newest message counted. If Gmail no longer has `history`, a search after this date catches up.
    var newest: Date?
    var scan: Scan?
}

/// A sent message's date and the values of its To, Cc and Bcc headers.
struct SentMessage: Sendable {
    let at: Date
    let headers: [String]
}

enum SentError: Error {
    /// Gmail no longer keeps history that far back.
    case historyExpired
}

/// What the index needs from Gmail. `Gmail` is the real one; tests use a fake.
protocol SentSource: Sendable {
    /// The mailbox's current history id.
    func historyNow() async throws -> String
    /// One page of Sent message ids, optionally only those after a date.
    func sentPage(after: Date?, page: String?) async throws -> (ids: [String], next: String?)
    /// Nil when the message is gone.
    func sentMessage(_ id: String) async throws -> SentMessage?
    /// One page of ids that gained the SENT label since `history`, and the history id to resume from.
    func sentSince(_ history: String, page: String?) async throws -> (ids: [String], next: String?, history: String)
}

extension SentIndex {
    /// Counts one message once for each distinct address on it.
    mutating func add(_ m: SentMessage) {
        // The first name given for each address on the message, or "" when none has one.
        var names: [String: String] = [:]
        var order: [String] = []
        for a in m.headers.flatMap(addresses) where !a.email.isEmpty {
            let key = a.email.lowercased()
            if names[key] == nil { order.append(key) }
            if names[key, default: ""].isEmpty { names[key] = cleanName(a.name, key) }
        }
        for key in order {
            let name = names[key]!
            var s = people[key] ?? Sent(name: name, sends: 0, last: m.at)
            s.sends += 1
            if m.at >= s.last {
                s.last = m.at
                if !name.isEmpty { s.name = name }
            } else if s.name.isEmpty {
                s.name = name
            }
            people[key] = s
        }
        if newest.map({ m.at > $0 }) ?? true { newest = m.at }
    }
}

/// Drops quotes, a name that only repeats the address, and undecoded MIME words.
private func cleanName(_ name: String, _ email: String) -> String {
    let n = name.trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
    if n.lowercased() == email || n.hasPrefix("=?") { return "" }
    return n
}

/// How likely Pascal is to want an address: more sends rank higher, and the weight halves every 90 days since the last.
func frecency(_ s: Sent, now: Date) -> Double {
    let days = max(0, now.timeIntervalSince(s.last) / 86400)
    return (1 + log2(Double(max(s.sends, 1)))) * pow(0.5, days / 90)
}

/// Contacts and the index as one list, best first, without `skip`.
/// A contact counts as much as one send today, so a curated contact beats an address mailed once years ago.
func everyone(contacts: [Person], sent: [String: Sent], skip: Set<String>, now: Date) -> [Person] {
    var rank: [String: (person: Person, score: Double)] = [:]
    for p in contacts {
        let key = p.email.lowercased()
        guard !skip.contains(key), rank[key] == nil else { continue }
        rank[key] = (p, 1 + (sent[key].map { frecency($0, now: now) } ?? 0))
    }
    for (key, s) in sent where !skip.contains(key) && rank[key] == nil {
        rank[key] = (Person(name: s.name, email: key), frecency(s, now: now))
    }
    return rank.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.person.email < $1.person.email }.map(\.person)
}

/// Runs `op` again while Gmail is busy or failing, or the network drops, waiting as long as Gmail asks or backing off to a minute.
func patiently<T>(isolation: isolated (any Actor)? = #isolation, tries: Int = 8, sleep: (TimeInterval) async throws -> Void, _ op: () async throws -> T) async throws -> T {
    for n in 0..<(tries - 1) {
        do {
            return try await op()
        } catch Gmail.Status.busy(let after) {
            try await sleep(after ?? min(pow(2, Double(n)), 60))
        } catch Gmail.Status.code(let c, _) where c >= 500 {
            try await sleep(min(pow(2, Double(n)), 60))
        } catch is URLError {
            try await sleep(min(pow(2, Double(n)), 60))
        }
    }
    return try await op()
}

@MainActor
final class Recipients {
    private(set) var index = SentIndex()
    /// Pascal's own addresses: the account and not-me.txt. Never suggested.
    var skip: Set<String> = [] { didSet { if skip != oldValue { cached = nil } } }

    private let file: URL?
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    /// Pause between reads in a scan, so a long scan stays well under Gmail's rate limit.
    private let pace: TimeInterval
    private let saveEvery: Int
    private var syncing = false
    private var cached: (book: Int, people: [Person])?

    /// `file` nil keeps the index in memory only, for demo mode.
    init(file: URL?, pace: TimeInterval = 0.05, saveEvery: Int = 500,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.file = file
        self.pace = pace
        self.saveEvery = saveEvery
        self.sleep = sleep
        if let file, let data = try? Data(contentsOf: file), let i = try? JSONDecoder().decode(SentIndex.self, from: data) {
            index = i
        }
    }

    /// Canned recipients for `POST_DEMO`. Jonas is mailed often and is not in the demo Contacts.
    static func demo() -> Recipients {
        let r = Recipients(file: nil)
        let day: TimeInterval = 86400
        r.index.people = [
            "jonas.weber@example.net": Sent(name: "Jonas Weber", sends: 37, last: Date().addingTimeInterval(-3 * day)),
            "lena@parkstudio.co": Sent(name: "Lena Park", sends: 12, last: Date().addingTimeInterval(-6 * day)),
            "lena.vogel@example.com": Sent(name: "Lena Vogel", sends: 1, last: Date().addingTimeInterval(-700 * day)),
            "me@example.org": Sent(name: "Me", sends: 90, last: Date()),
        ]
        r.index.history = "demo"
        return r
    }

    /// Contacts and the index merged and ranked. Rebuilt when either changes.
    func people(_ book: Book) -> [Person] {
        if let c = cached, c.book == book.version { return c.people }
        let p = everyone(contacts: book.people, sent: index.people, skip: skip, now: Date())
        cached = (book.version, p)
        return p
    }

    /// Brings the index up to date: the full scan first, or resumes it, then history since the last sync.
    /// A second call while one runs returns at once. A failure keeps what was read; the next call carries on.
    func sync(_ gmail: any SentSource) async throws {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        if index.history == nil {
            try await scan(gmail)
        }
        try await catchUp(gmail)
    }

    private func scan(_ gmail: any SentSource) async throws {
        if index.scan == nil {
            let anchor = try await patiently(sleep: sleep) { try await gmail.historyNow() }
            var ids: [String] = []
            var page: String?
            repeat {
                let p = page
                let r = try await patiently(sleep: sleep) { try await gmail.sentPage(after: nil, page: p) }
                ids += r.ids
                page = r.next
            } while page != nil
            index.people = [:]
            index.newest = nil
            index.scan = .init(anchor: anchor, pending: ids.reversed())
            save()
        }
        var n = 0
        while let id = index.scan?.pending.last {
            if let m = try await patiently(sleep: sleep, { try await gmail.sentMessage(id) }) { index.add(m) }
            index.scan?.pending.removeLast()
            n += 1
            // Suggestions refresh at each checkpoint, not on every read.
            if n % saveEvery == 0 {
                save()
                cached = nil
            }
            if pace > 0 { try await sleep(pace) }
        }
        index.history = index.scan?.anchor
        index.scan = nil
        cached = nil
        save()
    }

    private func catchUp(_ gmail: any SentSource) async throws {
        guard let start = index.history else { return }
        var ids: [String] = []
        var seen = Set<String>()
        var history = start
        do {
            var page: String?
            repeat {
                let p = page
                let r = try await patiently(sleep: sleep) { try await gmail.sentSince(start, page: p) }
                ids += r.ids.filter { seen.insert($0).inserted }
                history = r.history
                page = r.next
            } while page != nil
        } catch SentError.historyExpired {
            ids = []
            var page: String?
            // A second past the newest message counted, so it isn't counted twice.
            let after = index.newest?.addingTimeInterval(1)
            repeat {
                let p = page
                let r = try await patiently(sleep: sleep) { try await gmail.sentPage(after: after, page: p) }
                ids += r.ids.filter { seen.insert($0).inserted }
                page = r.next
            } while page != nil
            history = try await patiently(sleep: sleep) { try await gmail.historyNow() }
        }
        // Read every message before counting any, so a failure part way counts nothing twice next time.
        var read: [SentMessage] = []
        for id in ids {
            if let m = try await patiently(sleep: sleep, { try await gmail.sentMessage(id) }) { read.append(m) }
        }
        read.forEach { index.add($0) }
        if !read.isEmpty { cached = nil }
        if history != index.history || !ids.isEmpty {
            index.history = history
            save()
        }
    }

    /// In an owner-only folder, since it names everyone Pascal mails.
    private func save() {
        guard let file, let data = try? JSONEncoder().encode(index) else { return }
        Paths.ensure(file.deletingLastPathComponent())
        try? data.write(to: file, options: .atomic)
    }
}
