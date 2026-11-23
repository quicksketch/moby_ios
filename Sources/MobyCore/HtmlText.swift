import Foundation

/// Converts post descriptions between what the user types and what the site
/// stores. See specifications.md section 8.
///
/// When the site's description format is HTML, descriptions are sent
/// HTML-encoded, as the node form saves them. The app never renders
/// descriptions as HTML; it shows them as plain text.
public enum HtmlText {

    nonisolated(unsafe) private static let tag = try! NSRegularExpression(pattern: "<[a-zA-Z/!][^>]*>")
    nonisolated(unsafe) private static let blockBreak = try! NSRegularExpression(
        pattern: "(?i)<br\\s*/?>|</(p|div|li|h[1-6]|blockquote)>"
    )
    nonisolated(unsafe) private static let entity = try! NSRegularExpression(pattern: "&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);")
    private static let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]

    /// Escapes text for an HTML description.
    public static func encode(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for c in text {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }

    /// Decodes HTML entities, such as "&amp;" and "&#39;".
    public static func decodeEntities(_ text: String) -> String {
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in entity.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let name = ns.substring(with: match.range(at: 1))
            var decoded: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if name.hasPrefix("#") {
                decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                decoded = named[name]
            }
            result += decoded ?? ns.substring(with: match.range)
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// Whether a description contains markup, rather than only escaped text.
    public static func containsMarkup(_ html: String) -> Bool {
        tag.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)) != nil
    }

    /// Text for display, with markup removed.
    public static func toPlainText(_ description: String, isHtml: Bool) -> String {
        guard isHtml else { return description }
        let withBreaks = replace(blockBreak, in: description, with: "\n")
        return decodeEntities(replace(tag, in: withBreaks, with: ""))
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A stored description prepared for editing. `raw` means it contains
    /// markup and is edited as HTML, so its formatting isn't lost.
    public struct Editable: Equatable, Sendable {
        public var text: String
        public var raw: Bool
    }

    public static func toEditable(_ description: String, isHtml: Bool) -> Editable {
        if !isHtml { return Editable(text: description, raw: false) }
        if containsMarkup(description) { return Editable(text: description, raw: true) }
        return Editable(text: decodeEntities(description), raw: false)
    }

    /// Encodes edited text for saving.
    public static func fromEditable(_ text: String, raw: Bool, isHtml: Bool) -> String {
        isHtml && !raw ? encode(text) : text
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}
