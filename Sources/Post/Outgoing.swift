import Foundation

// What Post sends. The plain part is the markdown as typed, the HTML part is
// light markup with no font, size or color, and both end in the sign-off.

enum Outgoing {
    static let signOff = ["Have a beautiful day!", "P ツ", "", "-- ", "Short on purpose."]

    /// The body without trailing blank lines, exactly one empty line, then the sign-off.
    static func signed(_ body: String) -> [String] {
        var b = body.replacingOccurrences(of: "\r\n", with: "\n")
        while b.last?.isWhitespace == true { b.removeLast() }
        return (b.isEmpty ? [] : b.components(separatedBy: "\n") + [""]) + signOff
    }

    static func plain(_ body: String) -> String {
        signed(body).joined(separator: "\r\n") + "\r\n"
    }

    /// One div per line, as Gmail writes its own mail, and "- " lines as a list.
    static func html(_ body: String) -> String {
        var out = ""
        var inList = false
        for line in signed(body) {
            let item = line.hasPrefix("- ")
            if item != inList {
                out += item ? "<ul>" : "</ul>"
                inList = item
            }
            if item {
                out += "<li>\(inline(String(line.dropFirst(2))))</li>"
            } else if line.allSatisfy(\.isWhitespace) {
                out += "<div><br></div>"
            } else {
                out += "<div>\(inline(line))</div>"
            }
        }
        return out + (inList ? "</ul>" : "")
    }

    /// Bold, italic and links from Foundation's markdown parser. Everything else stays text.
    static func inline(_ s: String) -> String {
        guard let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return escape(s)
        }
        var out = ""
        for run in a.runs {
            var t = escape(String(a[run.range].characters))
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.emphasized) { t = "<i>\(t)</i>" }
            if intent.contains(.stronglyEmphasized) { t = "<b>\(t)</b>" }
            if let url = run.link { t = "<a href=\"\(escape(url.absoluteString))\">\(t)</a>" }
            out += t
        }
        return out
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// A header value with line breaks flattened, so nothing typed can start a new header.
    /// Plain ASCII stays as is; anything else becomes RFC 2047 encoded words of at most 45 bytes.
    static func word(_ s: String) -> String {
        let s = s.components(separatedBy: .newlines).joined(separator: " ")
        if s.allSatisfy(\.isASCII) { return s }
        var chunks = [""]
        for ch in s {
            if chunks[chunks.count - 1].utf8.count + String(ch).utf8.count > 45 { chunks.append("") }
            chunks[chunks.count - 1].append(ch)
        }
        return chunks.map { "=?UTF-8?B?\(Data($0.utf8).base64EncodedString())?=" }.joined(separator: "\r\n ")
    }

    static func address(_ a: Address) -> String {
        guard !a.name.isEmpty else { return a.email }
        guard a.name.allSatisfy(\.isASCII) else { return "\(word(a.name)) <\(a.email)>" }
        let quoted = word(a.name).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(quoted)\" <\(a.email)>"
    }

    /// The whole RFC 5322 message, ready for Gmail's send call. No From header, so Gmail fills in
    /// the account's own name and address.
    static func mime(to: [Address], cc: [Address], subject: String, body: String,
                     inReplyTo: String = "", references: String = "", boundary: String = "post-\(UUID().uuidString)") -> String {
        var h = ["To: \(to.map(address).joined(separator: ",\r\n "))"]
        if !cc.isEmpty { h.append("Cc: \(cc.map(address).joined(separator: ",\r\n "))") }
        h.append("Subject: \(word(subject))")
        let parent = word(inReplyTo).trimmingCharacters(in: .whitespaces)
        if !parent.isEmpty {
            h.append("In-Reply-To: \(parent)")
            h.append("References: \((word(references) + " " + parent).trimmingCharacters(in: .whitespaces))")
        }
        h += ["MIME-Version: 1.0", "Content-Type: multipart/alternative; boundary=\"\(boundary)\""]
        func part(_ type: String, _ s: String) -> String {
            "--\(boundary)\r\nContent-Type: \(type); charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n"
                + Data(s.utf8).base64EncodedString(options: .lineLength76Characters) + "\r\n"
        }
        return h.joined(separator: "\r\n") + "\r\n\r\n" + part("text/plain", plain(body)) + part("text/html", html(body)) + "--\(boundary)--\r\n"
    }
}

/// ⌘B, ⌘I and ⌘K in the composer.
enum Mark {
    case bold, italic, link

    var marks: (open: String, close: String) {
        switch self {
        case .bold: ("**", "**")
        case .italic: ("*", "*")
        case .link: ("[", "]()")
        }
    }

    /// Wraps the characters lo..<hi. Bold and italic keep the same text selected, or put an empty
    /// selection between the marks. A link leaves the caret between its parentheses, ready for the URL.
    func apply(_ s: String, _ lo: Int, _ hi: Int) -> (text: String, lo: Int, hi: Int) {
        let (open, close) = marks
        let a = s.index(s.startIndex, offsetBy: lo)
        let b = s.index(s.startIndex, offsetBy: hi)
        let text = String(s[..<a]) + open + String(s[a..<b]) + close + String(s[b...])
        if self == .link {
            let caret = hi + open.count + 2
            return (text, caret, caret)
        }
        return (text, lo + open.count, hi + open.count)
    }
}
