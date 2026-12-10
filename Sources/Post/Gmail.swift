import AppKit
import CryptoKit
import Foundation
import Network
import Security

// Gmail over REST. OAuth for a desktop client with a loopback redirect and
// PKCE, then: list unread inbox mail, read it in full, check it is still waiting,
// trash or archive it, send, and mark a replied message read.

struct Mail: Identifiable, Equatable, Sendable, Codable {
    let id: String
    let thread: String
    let from: String
    let subject: String
    let at: Date
}

enum Fail: Error {
    /// The refresh token is gone or revoked. Sign in again.
    case auth
    case other(String)
}

enum Paths {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/post")
    static let client = dir.appendingPathComponent("client.json")
    static let state = dir.appendingPathComponent("state.json")
    /// Addresses reply all leaves out, one per line. Pascal edits it by hand.
    static let notMe = dir.appendingPathComponent("not-me.txt")
    /// The sign-off under every mail, as typed. Pascal edits it by hand.
    static let signature = dir.appendingPathComponent("signature.txt")
    /// Everyone Pascal has mailed, from Sent. Post rebuilds it if it goes missing.
    static let recipients = dir.appendingPathComponent("recipients.json")

    /// Makes the folder if needed and keeps it owner-only, so no file in it is open to other users.
    static func ensure(_ folder: URL = dir) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }
}

/// The OAuth client Google Cloud hands out as a JSON download.
struct OAuthClient: Sendable {
    let id: String
    let secret: String

    static func load() -> OAuthClient? {
        struct Keys: Decodable { let client_id: String; let client_secret: String }
        struct File: Decodable { let installed: Keys?; let web: Keys? }
        guard let data = try? Data(contentsOf: Paths.client),
              let file = try? JSONDecoder().decode(File.self, from: data),
              let keys = file.installed ?? file.web
        else { return nil }
        return OAuthClient(id: keys.client_id, secret: keys.client_secret)
    }
}

/// The refresh token, as a generic password. The Rust build used the same item.
enum Keychain {
    private static var query: [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.post",
        kSecAttrAccount as String: "gmail-refresh-token",
    ] }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ token: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Fail.other("Keychain error \(status)") }
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

actor Gmail {
    private static let api = "https://gmail.googleapis.com/gmail/v1/users/me"
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    private static let scope = "https://www.googleapis.com/auth/gmail.modify"
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    private let client: OAuthClient
    private let refresh: String
    private var access: (token: String, until: Date)?
    private(set) var email = ""

    init(client: OAuthClient, refresh: String) {
        self.client = client
        self.refresh = refresh
    }

    /// The sign-in in the Keychain, if there is one. No network, so an offline start still reaches the schedule.
    static func stored(_ client: OAuthClient) -> Gmail? {
        Keychain.read().map { Gmail(client: client, refresh: $0) }
    }

    /// Run Google's consent screen in the browser and keep the refresh token.
    static func signIn(_ client: OAuthClient) async throws -> Gmail {
        let verifier = random(32)
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = random(16)
        let loopback = try Loopback()
        let (code, redirect) = try await loopback.code(state: state) { redirect in
            var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            url.queryItems = [
                .init(name: "client_id", value: client.id),
                .init(name: "redirect_uri", value: redirect),
                .init(name: "response_type", value: "code"),
                .init(name: "scope", value: scope),
                .init(name: "code_challenge", value: challenge),
                .init(name: "code_challenge_method", value: "S256"),
                .init(name: "state", value: state),
                .init(name: "access_type", value: "offline"),
                .init(name: "prompt", value: "consent"),
            ]
            NSWorkspace.shared.open(url.url!)
        }
        struct Grant: Decodable { let refresh_token: String? }
        let grant: Grant = try await post(tokenURL, [
            "code": code,
            "client_id": client.id,
            "client_secret": client.secret,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ])
        guard let refresh = grant.refresh_token else { throw Fail.other("Google sent no refresh token") }
        try Keychain.write(refresh)
        return Gmail(client: client, refresh: refresh)
    }

    /// The account's address, asked once.
    func me() async throws -> String {
        if email.isEmpty {
            struct Profile: Decodable { let emailAddress: String }
            let p: Profile = try await get("/profile", [])
            email = p.emailAddress
        }
        return email
    }

    /// Unread inbox mail that arrived in [after, before), in full, newest first, minus the ids in `skip`.
    /// Also returns every id the search listed, so the next round can skip them.
    func unread(after: Date, before: Date, skip: Set<String>) async throws -> (letters: [Letter], listed: Set<String>) {
        try await search("in:inbox is:unread after:\(Int(after.timeIntervalSince1970)) before:\(Int(before.timeIntervalSince1970))", skip: skip)
    }

    /// Mail matching the Gmail query `q`, in full, newest first, minus the ids in `skip`, plus every id listed.
    func search(_ q: String, skip: Set<String> = []) async throws -> (letters: [Letter], listed: Set<String>) {
        _ = try await me()
        struct Ref: Decodable { let id: String }
        struct List: Decodable { let messages: [Ref]? }
        // shortcut: one page of 100, enough for an hour of mail; page through if a round ever tops it.
        let list: List = try await get("/messages", [.init(name: "q", value: q), .init(name: "maxResults", value: "100")])

        let listed = Set((list.messages ?? []).map(\.id))

        // Read eight at a time. Gmail allows about 50 reads a second per user. Reading in full here
        // means opening a message later never waits on the network.
        _ = try await token()
        var refs = (list.messages ?? []).filter { !skip.contains($0.id) }.makeIterator()
        let letters = try await withThrowingTaskGroup(of: Letter.self) { group in
            for _ in 0..<8 {
                guard let ref = refs.next() else { break }
                group.addTask { try await self.letter(ref.id) }
            }
            var out: [Letter] = []
            while let l = try await group.next() {
                out.append(l)
                if let ref = refs.next() { group.addTask { try await self.letter(ref.id) } }
            }
            return out
        }
        return (letters.sorted { $0.at > $1.at }, listed)
    }

    func letter(_ id: String) async throws -> Letter {
        let m: GmailMessage = try await get("/messages/\(id)", [.init(name: "format", value: "full")])
        return Letter(m)
    }

    /// Send a raw RFC 5322 message. A reply names its thread so Gmail files it there.
    func send(_ raw: String, thread: String?) async throws {
        struct Send: Encodable { let raw: String; let threadId: String? }
        try await postJSON("/messages/send", Send(raw: base64url(Data(raw.utf8)), threadId: thread))
    }

    /// Clear UNREAD and leave the message in the inbox.
    func markRead(_ id: String) async throws {
        struct Modify: Encodable { let removeLabelIds: [String] }
        try await postJSON("/messages/\(id)/modify", Modify(removeLabelIds: ["UNREAD"]))
    }

    /// Mark read and take out of the inbox, so the archive holds no unread mail.
    func archive(_ id: String) async throws {
        struct Modify: Encodable { let removeLabelIds: [String] }
        try await postJSON("/messages/\(id)/modify", Modify(removeLabelIds: ["INBOX", "UNREAD"]))
    }

    /// The ids from `ids` that are still unread in the inbox. Mail read, archived or deleted elsewhere drops out.
    func stillUnread(_ ids: [String]) async throws -> Set<String> {
        _ = try await token()
        var refs = ids.makeIterator()
        return try await withThrowingTaskGroup(of: (String, Bool).self) { group in
            for _ in 0..<8 {
                guard let id = refs.next() else { break }
                group.addTask { (id, try await self.waiting(id)) }
            }
            var out = Set<String>()
            while let (id, live) = try await group.next() {
                if live { out.insert(id) }
                if let id = refs.next() { group.addTask { (id, try await self.waiting(id)) } }
            }
            return out
        }
    }

    private func waiting(_ id: String) async throws -> Bool {
        struct Labels: Decodable { let labelIds: [String]? }
        do {
            let m: Labels = try await get("/messages/\(id)", [.init(name: "format", value: "minimal")])
            let labels = Set(m.labelIds ?? [])
            return labels.contains("INBOX") && labels.contains("UNREAD")
        } catch Status.code(404, _) {
            // Deleted for good.
            return false
        }
    }

    /// Move one message to Trash, where Gmail keeps it for 30 days.
    func trash(_ id: String) async throws {
        try await postJSON("/messages/\(id)/trash", [String: String]())
    }

    private func token() async throws -> String {
        if let a = access, Date() < a.until { return a.token }
        struct Access: Decodable { let access_token: String; let expires_in: Double? }
        let a: Access
        do {
            a = try await Self.post(Self.tokenURL, [
                "client_id": client.id,
                "client_secret": client.secret,
                "refresh_token": refresh,
                "grant_type": "refresh_token",
            ])
        } catch Status.code(let c, _) where c == 400 || c == 401 {
            // Google answers 400 invalid_grant when the token was revoked or expired.
            throw Fail.auth
        }
        access = (a.access_token, Date().addingTimeInterval((a.expires_in ?? 3600) - 60))
        return a.access_token
    }

    private func postJSON<T: Encodable>(_ path: String, _ body: T) async throws {
        var req = URLRequest(url: URL(string: Self.api + path)!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        do {
            _ = try await Self.send(req)
        } catch Status.code(401, let b) {
            access = nil
            throw Status.code(401, b)
        }
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> T {
        var url = URLComponents(string: Self.api + path)!
        if !query.isEmpty { url.queryItems = query }
        var req = URLRequest(url: url.url!)
        req.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        do {
            return try JSONDecoder().decode(T.self, from: try await Self.send(req))
        } catch Status.code(401, let body) {
            // An API 401 means a stale access token, not a lost sign-in. Fetch a fresh one next time.
            access = nil
            throw Status.code(401, body)
        }
    }

    // MARK: HTTP

    enum Status: Error {
        case code(Int, String)
        /// Rate limited. Retry after this many seconds when Gmail says.
        case busy(TimeInterval?)
    }

    private static func post<T: Decodable>(_ url: URL, _ form: [String: String]) async throws -> T {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(form.map { "\(encode($0.key))=\(encode($0.value))" }.joined(separator: "&").utf8)
        return try JSONDecoder().decode(T.self, from: try await send(req))
    }

    private static func send(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let body = String(decoding: data, as: UTF8.self)
            // Gmail says 403 rateLimitExceeded or userRateLimitExceeded when a user reads too fast.
            if code == 429 || (code == 403 && body.range(of: "ratelimitexceeded", options: .caseInsensitive) != nil) {
                throw Status.busy(http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
            }
            throw Status.code(code, String(body.prefix(300)))
        }
        return data
    }
}

// MARK: Sent, for the recipient index

extension Gmail: SentSource {
    func historyNow() async throws -> String {
        struct Profile: Decodable { let historyId: String }
        let p: Profile = try await get("/profile", [])
        return p.historyId
    }

    func sentPage(after: Date?, page: String?) async throws -> (ids: [String], next: String?) {
        struct Ref: Decodable { let id: String }
        struct List: Decodable { let messages: [Ref]?; let nextPageToken: String? }
        var q = [URLQueryItem(name: "labelIds", value: "SENT"), .init(name: "maxResults", value: "500")]
        if let after { q.append(.init(name: "q", value: "after:\(Int(after.timeIntervalSince1970))")) }
        if let page { q.append(.init(name: "pageToken", value: page)) }
        let l: List = try await get("/messages", q)
        return ((l.messages ?? []).map(\.id), l.nextPageToken)
    }

    func sentMessage(_ id: String) async throws -> SentMessage? {
        let q: [URLQueryItem] = [.init(name: "format", value: "metadata")]
            + ["To", "Cc", "Bcc"].map { .init(name: "metadataHeaders", value: $0) }
        do {
            let m: GmailMessage = try await get("/messages/\(id)", q)
            let at = Date(timeIntervalSince1970: (Double(m.internalDate ?? "") ?? 0) / 1000)
            return SentMessage(at: at, headers: (m.payload?.headers ?? []).map(\.value))
        } catch Status.code(404, _) {
            return nil
        }
    }

    func sentSince(_ history: String, page: String?) async throws -> (ids: [String], next: String?, history: String) {
        struct Message: Decodable { let id: String; let labelIds: [String]? }
        struct Added: Decodable { let message: Message; let labelIds: [String]? }
        struct Record: Decodable { let messagesAdded: [Added]?; let labelsAdded: [Added]? }
        struct Page: Decodable { let history: [Record]?; let nextPageToken: String?; let historyId: String }
        var q: [URLQueryItem] = [
            .init(name: "startHistoryId", value: history),
            .init(name: "labelId", value: "SENT"),
            .init(name: "historyTypes", value: "messageAdded"),
            .init(name: "historyTypes", value: "labelAdded"),
            .init(name: "maxResults", value: "500"),
        ]
        if let page { q.append(.init(name: "pageToken", value: page)) }
        let p: Page
        do {
            p = try await get("/history", q)
        } catch Status.code(404, _) {
            throw SentError.historyExpired
        }
        // A new sent message, or one that became sent (a draft goes out).
        let ids = (p.history ?? []).flatMap { r in
            (r.messagesAdded ?? []).filter { $0.message.labelIds?.contains("SENT") ?? false }.map(\.message.id)
                + (r.labelsAdded ?? []).filter { $0.labelIds?.contains("SENT") ?? false }.map(\.message.id)
        }
        return (ids, p.nextPageToken, p.historyId)
    }
}

/// Waits on 127.0.0.1 for Google's redirect and hands back the code.
private final class Loopback: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "post.loopback")
    // Every handler runs on `queue`, so these need no lock.
    private var cont: CheckedContinuation<(String, String), Error>?
    private var redirect = ""

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    /// Calls `open` with the redirect URI once listening, then returns (code, redirect).
    func code(state: String, open: @escaping @Sendable (String) -> Void) async throws -> (String, String) {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                self.cont = cont
                self.listener.stateUpdateHandler = { [self] s in
                    switch s {
                    case .ready:
                        redirect = "http://127.0.0.1:\(listener.port!.rawValue)"
                        let r = redirect
                        DispatchQueue.main.async { open(r) }
                    case .failed(let e):
                        finish(.failure(Fail.other(e.localizedDescription)))
                    default:
                        break
                    }
                }
                self.listener.newConnectionHandler = { [self] conn in serve(conn, state: state) }
                self.listener.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 300) { self.finish(.failure(Fail.other("Sign-in timed out"))) }
            }
        }
    }

    private func serve(_ conn: NWConnection, state: String) {
        conn.start(queue: queue)
        // Browsers also open idle preconnect sockets and ask for /favicon.ico. Only the redirect carries our state.
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [self] data, _, _, _ in
            let line = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\r\n").first ?? ""
            let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let items = URLComponents(string: "http://x\(path)")?.queryItems ?? []
            let value = { (k: String) in items.first { $0.name == k }?.value }
            guard value("state") == state else {
                conn.send(content: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n".utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            let code = value("code")
            let body = code != nil ? "Post is signed in. You can close this tab." : "Sign-in was cancelled. Try again from Post."
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            conn.send(content: Data(reply.utf8), completion: .contentProcessed { _ in conn.cancel() })
            finish(code.map { .success($0) } ?? .failure(Fail.other(value("error") ?? "Sign-in failed")))
        }
    }

    private func finish(_ r: Result<String, Error>) {
        guard let c = cont else { return }
        cont = nil
        listener.cancel()
        c.resume(with: r.map { ($0, redirect) })
    }
}

/// The display name from a From header, or the address when there is none.
func senderName(_ from: String) -> String {
    let from = from.trimmingCharacters(in: .whitespaces)
    if let lt = from.firstIndex(of: "<") {
        let name = from[..<lt].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { return name }
    }
    return from.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
}

private let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

/// Percent-encode everything outside RFC 3986's unreserved set.
func encode(_ s: String) -> String {
    s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
}

private func random(_ bytes: Int) -> String {
    var buf = [UInt8](repeating: 0, count: bytes)
    precondition(SecRandomCopyBytes(kSecRandomDefault, bytes, &buf) == errSecSuccess)
    return base64url(Data(buf))
}

private func base64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}
