import AppKit
import Foundation

// The mail carrier: the schedule, the Gmail connection and the round on screen.
// A 30-second timer and the wake notification check whether a round is due.

/// What survives a restart, in ~/.config/post/state.json. The Rust build wrote the same shape.
struct Saved: Codable {
    /// The last round, in epoch seconds. The next one asks for mail after it.
    var last: Int64
    var every: Int
    var early_day: String
    var early: Int
    /// Ids the last round's search listed. Rounds overlap, and these keep the overlap from showing mail twice.
    var seen: [String]?
    /// The round on screen, so a quit or an update mid-round doesn't lose what is left of it.
    var rows: [Mail]?
}

/// Gmail's search can lag behind delivery by a few seconds. Each round looks this far back past
/// the last one, so mail that landed just before a round but wasn't searchable yet still shows.
private let overlap: TimeInterval = 600

enum Act { case open, trash, keep }

/// Removes the `gone` ids and keeps the selection on the same mail when it survives.
func prune(_ rows: [Mail], sel: Int, gone: Set<String>) -> ([Mail], Int) {
    let current = rows.indices.contains(sel) ? rows[sel].id : nil
    let kept = rows.filter { !gone.contains($0.id) }
    return (kept, kept.firstIndex { $0.id == current } ?? min(sel, max(kept.count - 1, 0)))
}

@MainActor
final class Carrier: ObservableObject {
    enum Phase { case starting, needClient, needSignIn, signingIn, ready }

    @Published private(set) var phase = Phase.starting
    @Published private(set) var rows: [Mail] = [] {
        didSet {
            saved.rows = rows
            save()
        }
    }
    @Published var sel = 0
    /// Rows handled since the list was last empty. Lights the meter.
    @Published private(set) var done = 0
    @Published private(set) var delivered: Date?
    @Published private(set) var saved: Saved
    @Published private(set) var error: String?
    /// The full window, opened from the button. Gives way to the button again when Post loses focus.
    @Published var peek = false

    let demo = ProcessInfo.processInfo.environment["POST_DEMO"] != nil
    private var gmail: Gmail?
    private var email = ""
    private var fetching = false
    private var timer: Timer?

    var small: Bool { phase == .ready && rows.isEmpty && !peek }
    var next: Date { Schedule.nextSlot(after: Date(timeIntervalSince1970: TimeInterval(saved.last)), every: saved.every) }
    var earlyToday: Int { saved.early_day == Self.today() ? saved.early : 0 }

    init() {
        let file = demo ? nil : (try? Data(contentsOf: Paths.state)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        saved = file ?? Saved(last: Int64(Date().timeIntervalSince1970) - 3600, every: 60, early_day: "", early: 0)
        rows = saved.rows ?? []
        if !rows.isEmpty { delivered = Date(timeIntervalSince1970: TimeInterval(saved.last)) }
        connect()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.tick() }
        }
        // Lets macOS batch the wakeups. A round a few seconds late is fine.
        timer?.tolerance = 10
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { [weak self] in
                self?.recheck()
                self?.tick()
            }
        }
        recheck()
        tick()
    }

    /// Drops rows on screen that were read, archived or deleted in Gmail while Post was closed or asleep.
    /// A failed check keeps every row.
    private func recheck() {
        guard phase == .ready, let gmail, !rows.isEmpty else { return }
        let ids = rows.map(\.id)
        Task {
            do {
                let gone = Set(ids).subtracting(try await gmail.stillUnread(ids))
                guard !gone.isEmpty else { return }
                (rows, sel) = prune(rows, sel: sel, gone: gone)
            } catch Fail.auth {
                signOut()
            } catch {}
        }
    }

    private func connect() {
        if demo {
            email = "demo@example.com"
            // POST_DEMO=signin shows the sign-in screen.
            phase = ProcessInfo.processInfo.environment["POST_DEMO"] == "signin" ? .needSignIn : .ready
        } else if let client = OAuthClient.load() {
            gmail = Gmail.stored(client)
            phase = gmail == nil ? .needSignIn : .ready
        } else {
            phase = .needClient
        }
    }

    func signIn() {
        guard !demo, let client = OAuthClient.load() else { return phase = .needClient }
        phase = .signingIn
        Task {
            do {
                gmail = try await Gmail.signIn(client)
                phase = .ready
                error = nil
                tick()
            } catch {
                phase = .needSignIn
                self.error = Self.describe(error)
            }
        }
    }

    func tick() {
        if phase == .ready && Schedule.due(last: Date(timeIntervalSince1970: TimeInterval(saved.last)), now: Date(), every: saved.every) {
            deliver()
        }
    }

    func fetchNow() {
        guard phase == .ready, !fetching else { return }
        saved.early = earlyToday + 1
        saved.early_day = Self.today()
        deliver()
    }

    func setEvery(_ n: Int) {
        saved.every = n
        save()
        tick()
    }

    /// One round: unread inbox mail in [last - overlap, now), minus what the last round already listed.
    private func deliver() {
        guard !fetching else { return }
        fetching = true
        let now = Date()
        let after = Date(timeIntervalSince1970: TimeInterval(saved.last)).addingTimeInterval(-overlap)
        let skip = Set(saved.seen ?? [])
        Task {
            defer { fetching = false }
            do {
                let mail: [Mail]
                if let gmail {
                    let round = try await gmail.unread(after: after, before: now, skip: skip)
                    mail = round.mail
                    saved.seen = Array(round.listed)
                    email = await gmail.email
                } else if demo {
                    mail = Self.demoMail(now)
                } else {
                    return
                }
                saved.last = Int64(now.timeIntervalSince1970)
                save()
                error = nil
                land(mail, at: now)
            } catch Fail.auth {
                signOut()
            } catch {
                self.error = Self.describe(error)
            }
        }
    }

    private func land(_ mail: [Mail], at: Date) {
        if rows.isEmpty {
            done = 0
            sel = 0
        }
        let fresh = mail.filter { m in !rows.contains { $0.id == m.id } }
        // Newest stay on top, so a later round goes above what is left of the last.
        if !fresh.isEmpty {
            if !rows.isEmpty { sel += fresh.count }
            rows.insert(contentsOf: fresh, at: 0)
            delivered = at
        } else if rows.isEmpty {
            delivered = at
        }
    }

    func act(_ i: Int, _ act: Act) {
        guard rows.indices.contains(i) else { return }
        let m = rows.remove(at: i)
        switch act {
        case .open:
            var url = URLComponents(string: "https://mail.google.com/mail/")!
            url.queryItems = [.init(name: "authuser", value: email)]
            url.fragment = "all/\(m.thread)"
            if let u = url.url { NSWorkspace.shared.open(u) }
        case .trash:
            if let gmail {
                Task {
                    do { try await gmail.trash(m.id) } catch Fail.auth { signOut() } catch { self.error = Self.describe(error) }
                }
            }
        case .keep:
            break
        }
        done += 1
        sel = min(sel, max(rows.count - 1, 0))
    }

    func keepAll() {
        done += rows.count
        rows = []
        sel = 0
    }

    func move(_ step: Int) {
        sel = min(max(sel + step, 0), max(rows.count - 1, 0))
    }

    private func signOut() {
        Keychain.delete()
        gmail = nil
        phase = .needSignIn
    }

    private func save() {
        guard !demo, let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: Paths.dir, withIntermediateDirectories: true)
        try? data.write(to: Paths.state, options: .atomic)
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func today() -> String { dayFormat.string(from: Date()) }

    private static func describe(_ e: Error) -> String {
        switch e {
        case Fail.other(let s): s
        case Gmail.Status.code(let c, let body): "HTTP \(c): \(body)"
        default: e.localizedDescription
        }
    }

    /// `POST_DEMO=empty` delivers nothing, to show the button.
    private static func demoMail(_ now: Date) -> [Mail] {
        if ProcessInfo.processInfo.environment["POST_DEMO"] == "empty" { return [] }
        return [
            ("Lena Hoffmann", "Re: ESADE masterclass dates for March"),
            ("Substack", "Your weekly stats for radical Briefing"),
            ("United Airlines", "Your trip to SFO is coming up"),
            ("Marc Schröder", "Quick question about the OUTLEARN foreword"),
            ("Google Calendar", "Updated invitation: Board prep @ Tue 10am"),
            ("Patagonia", "The Black Friday sale ends tonight"),
            ("Berkeley Haas", "Speaker logistics and parking"),
        ].enumerated().map { i, m in
            Mail(id: "demo-\(Int(now.timeIntervalSince1970))-\(i)", thread: "demo-\(i)", from: m.0, subject: m.1, at: now.addingTimeInterval(Double(-240 * i)))
        }
    }
}
