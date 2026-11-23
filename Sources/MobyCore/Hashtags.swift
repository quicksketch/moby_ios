import Foundation

/// Finds hashtags in descriptions by the same rules as the site, so the app can
/// show them as tags while the user types. See SPECIFICATIONS.md section 7.
public enum Hashtags {

    /// A "#" and a letter, then letters, marks, numbers, "_" and "-". It must
    /// start the text or follow whitespace, "(" or "[", so the "#" in a link or
    /// an HTML entity isn't one.
    nonisolated(unsafe) private static let pattern = try! NSRegularExpression(
        pattern: #"(?:^|(?<=[\s(\[]))#(\p{L}[\p{L}\p{M}\p{N}_-]*)"#
    )

    /// The hashtags in a text, without their "#", each once, in order.
    public static func find(_ text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        let tags = pattern.matches(in: text, range: range).compactMap { match -> String? in
            guard let r = Range(match.range(at: 1), in: text) else { return nil }
            var tag = String(text[r])
            while tag.hasSuffix("-") { tag.removeLast() }
            return tag
        }
        return clean(tags)
    }

    /// Tidies tags as the site does: trims them, removes a leading "#",
    /// collapses whitespace, and removes empty tags and duplicates, which
    /// differ only in letter case.
    public static func clean(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in tags {
            var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while tag.hasPrefix("#") { tag.removeFirst() }
            tag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { continue }
            result.append(tag)
        }
        return result
    }

    /// Whether two tags are the same tag, which ignores letter case.
    public static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
}
