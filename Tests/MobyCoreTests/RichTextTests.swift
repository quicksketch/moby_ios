import Foundation
import XCTest
@testable import MobyCore

/// The shared cases in Fixtures/rich-text.json, a copy of
/// moby_docs/fixtures/rich-text.json, which the Android app's RichTextTest
/// runs too.
final class RichTextTests: XCTestCase {
    private struct Fixtures: Decodable {
        struct Case: Decodable {
            let name: String
            let html: String
            let tags: [String]
            let result: String?
        }
        let editable: [Case]
        let display: [Case]
    }

    private func fixtures() throws -> Fixtures {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/rich-text.json")
        return try JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
    }

    func testEditableCases() throws {
        for c in try fixtures().editable {
            let tags = RichTags(c.tags)
            let result = RichText.editable(c.html, tags: tags).map { RichText.write($0, tags: tags) }
            XCTAssertEqual(result, c.result, c.name)
        }
    }

    func testDisplayCases() throws {
        for c in try fixtures().display {
            let tags = RichTags(c.tags)
            XCTAssertEqual(RichText.write(RichText.display(c.html, tags: tags), tags: tags), c.result, c.name)
        }
    }

    func testReadsSpans() {
        let document = RichText.editable("<p><strong>a <em>b</em></strong> <a href=\"https://x.org\">c</a></p><p>d</p>", tags: RichTags(["p", "strong", "em", "a"]))
        XCTAssertEqual(document, RichDocument([
            [RichSpan("a ", styles: [.bold]), RichSpan("b", styles: [.bold, .italic]), RichSpan(" "), RichSpan("c", link: "https://x.org")],
            [RichSpan("d")],
        ]))
        XCTAssertEqual(document?.plainText, "a b c\nd")
    }

    func testTags() {
        let tags = RichTags(["p", "b", "del", "a"])
        XCTAssertEqual(tags.tag(for: .bold), "b")
        XCTAssertEqual(tags.tag(for: .strikethrough), "del")
        XCTAssertEqual(tags.styles, [.bold, .strikethrough])
        XCTAssertTrue(tags.offersLinks)
        XCTAssertTrue(tags.offersFormatting)
        XCTAssertFalse(RichTags(["p", "br"]).offersFormatting)
        XCTAssertTrue(RichTags(["a"]).offersFormatting)
    }

    func testNormalizesLinks() {
        XCTAssertEqual(RichText.normalizeLink(" example.com/a?b=1 "), "https://example.com/a?b=1")
        XCTAssertEqual(RichText.normalizeLink("http://example.com"), "http://example.com")
        XCTAssertEqual(RichText.normalizeLink("HTTPS://Example.com"), "HTTPS://Example.com")
        XCTAssertEqual(RichText.normalizeLink("mailto:me@example.com"), "mailto:me@example.com")
        XCTAssertNil(RichText.normalizeLink(""))
        XCTAssertNil(RichText.normalizeLink("javascript://alert(1)"))
        XCTAssertNil(RichText.normalizeLink("ftp://example.com"))
        XCTAssertNil(RichText.normalizeLink("two words"))
        XCTAssertNil(RichText.normalizeLink("https://"))
        XCTAssertNil(RichText.normalizeLink("mailto:"))
    }
}
