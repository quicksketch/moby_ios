import Foundation

/// A text style the formatted description editor supports. Links are kept
/// separately, since they have a URL.
public enum TextStyle: String, CaseIterable, Sendable {
    case bold, italic, underline, strikethrough

    /// The tags for the style, preferred first. A site's tags pick the one
    /// it uses.
    public var tags: [String] {
        switch self {
        case .bold: ["strong", "b"]
        case .italic: ["em", "i"]
        case .underline: ["u"]
        case .strikethrough: ["s", "del", "strike"]
        }
    }

    static func of(tag: String) -> TextStyle? {
        allCases.first { $0.tags.contains(tag) }
    }
}

/// A piece of text with the same styles and link throughout.
public struct RichSpan: Equatable, Sendable {
    public var text: String
    public var styles: Set<TextStyle>
    public var link: String?

    public init(_ text: String, styles: Set<TextStyle> = [], link: String? = nil) {
        self.text = text
        self.styles = styles
        self.link = link
    }

    func sameFormat(as other: RichSpan) -> Bool { styles == other.styles && link == other.link }
}

/// A description as paragraphs of styled text.
public struct RichDocument: Equatable, Sendable {
    public var paragraphs: [[RichSpan]]

    public init(_ paragraphs: [[RichSpan]] = []) {
        self.paragraphs = paragraphs
    }

    /// The text without formatting, with paragraphs on separate lines.
    public var plainText: String {
        paragraphs.map { $0.map(\.text).joined() }.joined(separator: "\n")
    }
}

/// The formatting a site's description format keeps: discovery's
/// `description.tags`. See SPECIFICATIONS.md section 8.
public struct RichTags: Equatable, Sendable {
    public enum Paragraphs: Sendable { case p, br, newlines }

    public let tags: [String]

    public init(_ tags: [String]) {
        self.tags = tags
    }

    /// The tag a style is written with, or nil if the site doesn't keep it.
    public func tag(for style: TextStyle) -> String? {
        style.tags.first { tags.contains($0) }
    }

    public func offers(_ style: TextStyle) -> Bool { tag(for: style) != nil }
    public var offersLinks: Bool { tags.contains("a") }
    /// The styles the site keeps, in toolbar order.
    public var styles: [TextStyle] { TextStyle.allCases.filter(offers) }
    /// Whether descriptions are edited as formatted text.
    public var offersFormatting: Bool { !styles.isEmpty || offersLinks }

    public var paragraphs: Paragraphs {
        tags.contains("p") ? .p : tags.contains("br") ? .br : .newlines
    }
}

/// Reads and writes formatted descriptions. See SPECIFICATIONS.md section 8,
/// and the shared cases in moby_docs/fixtures/rich-text.json.
public enum RichText {

    /// The tags the editor reads.
    static let knownTags = Set(["p", "br", "a"] + TextStyle.allCases.flatMap(\.tags))
    /// Tags whose ends break lines when displaying.
    private static let blockTags: Set<String> = ["p", "div", "li", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote"]

    private static let token = try! NSRegularExpression(
        pattern: "<!--[\\s\\S]*?(?:-->|$)|<![^>]*>|<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:[^>\"']|\"[^\"]*\"|'[^']*')*)>"
    )
    private static let attribute = try! NSRegularExpression(
        pattern: "([^\\s=/>\"']+)(?:\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+)))?"
    )

    /// Reads a description for the formatted editor, or returns nil if it
    /// has something the editor can't keep, so it's edited as raw HTML.
    public static func editable(_ html: String, tags: RichTags) -> RichDocument? {
        guard let document = parse(html, strict: true) else { return nil }
        for span in document.paragraphs.joined() {
            if span.link != nil && !tags.offersLinks { return nil }
            if span.styles.contains(where: { !tags.offers($0) }) { return nil }
        }
        return document
    }

    /// Reads a description for display, keeping only the formatting the
    /// site keeps.
    public static func display(_ html: String, tags: RichTags) -> RichDocument {
        var document = parse(html, strict: false) ?? RichDocument()
        for p in document.paragraphs.indices {
            for s in document.paragraphs[p].indices {
                document.paragraphs[p][s].styles = document.paragraphs[p][s].styles.filter(tags.offers)
                if !tags.offersLinks { document.paragraphs[p][s].link = nil }
            }
            document.paragraphs[p] = merged(document.paragraphs[p])
        }
        return document
    }

    /// Writes a document as HTML, using only the site's tags.
    public static func write(_ document: RichDocument, tags: RichTags) -> String {
        let paragraphs = document.paragraphs.map { writeParagraph($0, tags: tags) }.filter { !$0.isEmpty }
        let html: String
        switch tags.paragraphs {
        case .p: html = paragraphs.map { "<p>\($0)</p>" }.joined(separator: "\n")
        case .br: html = paragraphs.joined(separator: "<br>")
        case .newlines: html = paragraphs.joined(separator: "\n\n")
        }
        return html.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A link's address as typed, made ready to save: `https://` is added
    /// when there's no scheme. Returns nil unless it's an http, https or
    /// mailto address.
    public static func normalizeLink(_ typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let lower = text.lowercased()
        if !lower.hasPrefix("mailto:") && !lower.contains("://") {
            text = "https://" + text
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https":
            guard let host = url.host, !host.isEmpty else { return nil }
            return text
        case "mailto":
            return text.count > "mailto:".count ? text : nil
        default:
            return nil
        }
    }

    // MARK: - Writing

    private enum Mark: Equatable {
        case link(String)
        case style(String)
    }

    private static func writeParagraph(_ spans: [RichSpan], tags: RichTags) -> String {
        var out = ""
        var open: [Mark] = []
        func close(to count: Int) {
            while open.count > count {
                switch open.removeLast() {
                case .link: out += "</a>"
                case .style(let tag): out += "</\(tag)>"
                }
            }
        }
        for span in spans where !span.text.isEmpty {
            var marks: [Mark] = []
            if let link = span.link, tags.offersLinks { marks.append(.link(link)) }
            for style in TextStyle.allCases where span.styles.contains(style) {
                if let tag = tags.tag(for: style) { marks.append(.style(tag)) }
            }
            var shared = 0
            while shared < open.count && shared < marks.count && open[shared] == marks[shared] { shared += 1 }
            close(to: shared)
            for mark in marks[shared...] {
                switch mark {
                case .link(let href): out += "<a href=\"\(HtmlText.encode(href))\">"
                case .style(let tag): out += "<\(tag)>"
                }
                open.append(mark)
            }
            out += HtmlText.encode(span.text)
        }
        close(to: 0)
        return out
    }

    // MARK: - Reading

    private struct Element {
        let name: String
        let style: TextStyle?
        let link: String?
    }

    /// Reads HTML into paragraphs. When `strict`, returns nil for anything
    /// the editor can't keep: other tags, attributes, or comments. Otherwise
    /// other tags are removed, keeping their text, and block tags break
    /// paragraphs.
    static func parse(_ html: String, strict: Bool) -> RichDocument? {
        var reader = Reader()
        var stack: [Element] = []
        var pDepth = 0
        let ns = html as NSString
        var last = 0

        func addText(_ raw: String) {
            let styles = Set(stack.compactMap(\.style))
            let link = stack.last { $0.link != nil }?.link
            // Outside <p>, newlines end paragraphs.
            let lines = pDepth > 0 ? [raw] : raw.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() {
                if i > 0 { reader.endParagraph() }
                reader.add(line, styles: styles, link: link)
            }
        }

        for match in token.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            addText(ns.substring(with: NSRange(location: last, length: match.range.location - last)))
            last = match.range.location + match.range.length
            guard match.range(at: 2).location != NSNotFound else {
                // A comment or declaration.
                if strict { return nil }
                continue
            }
            let closing = match.range(at: 1).length > 0
            let name = ns.substring(with: match.range(at: 2)).lowercased()
            let attributes = parseAttributes(ns.substring(with: match.range(at: 3)))
            let known = knownTags.contains(name)
            if strict {
                guard known else { return nil }
                if name == "a" && !closing {
                    guard attributes.count == 1, attributes["href"] != nil else { return nil }
                } else if !attributes.isEmpty {
                    return nil
                }
            }
            if name == "br" {
                reader.endParagraph()
            } else if name == "p" || (!strict && blockTags.contains(name)) {
                reader.endParagraph()
                if name == "p" { pDepth = max(0, pDepth + (closing ? -1 : 1)) }
            } else if known {
                if closing {
                    if let index = stack.lastIndex(where: { $0.name == name }) { stack.removeSubrange(index...) }
                } else {
                    let href = name == "a" ? attributes["href"].map { HtmlText.decodeEntities($0) } : nil
                    stack.append(Element(name: name, style: TextStyle.of(tag: name), link: href))
                }
            }
        }
        addText(ns.substring(from: last))
        reader.endParagraph()
        return RichDocument(reader.paragraphs)
    }

    private static func parseAttributes(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        let ns = text as NSString
        for match in attribute.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            let value = (2...4).lazy.map { match.range(at: $0) }.first { $0.location != NSNotFound }.map(ns.substring(with:)) ?? ""
            result[name] = value
        }
        return result
    }

    /// Collects paragraphs, collapsing whitespace as HTML does.
    private struct Reader {
        var paragraphs: [[RichSpan]] = []
        var current: [RichSpan] = []

        mutating func add(_ raw: String, styles: Set<TextStyle>, link: String?) {
            var text = collapse(raw)
            text = HtmlText.decodeEntities(text).replacingOccurrences(of: "\u{00A0}", with: " ")
            // One space where two pieces of text meet, and none at the start.
            let previous = current.last?.text
            if text.hasPrefix(" ") && (previous == nil || previous!.hasSuffix(" ")) {
                text.removeFirst()
            }
            guard !text.isEmpty else { return }
            let span = RichSpan(text, styles: styles, link: link)
            if let last = current.last, last.sameFormat(as: span) {
                current[current.count - 1].text += text
            } else {
                current.append(span)
            }
        }

        mutating func endParagraph() {
            var spans = current
            current = []
            // Removes spaces at the end.
            while var last = spans.last {
                while last.text.hasSuffix(" ") { last.text.removeLast() }
                if last.text.isEmpty { spans.removeLast() } else { spans[spans.count - 1] = last; break }
            }
            if !spans.isEmpty { paragraphs.append(spans) }
        }

        private func collapse(_ text: String) -> String {
            var out = ""
            var space = false
            for c in text {
                // HTML's whitespace, not other spaces. "\r\n" is one Character.
                if c.unicodeScalars.allSatisfy({ " \t\n\r\u{0C}".unicodeScalars.contains($0) }) {
                    if !space { out.append(" ") }
                    space = true
                } else {
                    out.append(c)
                    space = false
                }
            }
            return out
        }
    }

    private static func merged(_ spans: [RichSpan]) -> [RichSpan] {
        var out: [RichSpan] = []
        for span in spans {
            if let last = out.last, last.sameFormat(as: span) {
                out[out.count - 1].text += span.text
            } else {
                out.append(span)
            }
        }
        return out
    }
}
