import XCTest
@testable import MobyCore

/// The same cases as the Android app's HashtagsTest, HtmlTextTest and
/// LoginUrlTest, so both apps follow the same rules.
final class HashtagsTests: XCTestCase {
    func testFindsHashtags() {
        XCTAssertEqual(Hashtags.find("Out #hiking today, #Rocky-Mountains-! and #snow_day."), ["hiking", "Rocky-Mountains", "snow_day"])
    }
    func testFindsHashtagsAtTheStartAndAfterBrackets() {
        XCTAssertEqual(Hashtags.find("#first line\n(#inside)"), ["first", "inside"])
    }
    func testIgnoresLinksEntitiesAndNumbers() {
        XCTAssertEqual(Hashtags.find("a#b http://x.com/#frag &#39; #123 # alone"), [])
    }
    func testFindsLettersInOtherLanguages() {
        XCTAssertEqual(Hashtags.find("#café #東京"), ["café", "東京"])
    }
    func testRemovesDuplicatesIgnoringCase() {
        XCTAssertEqual(Hashtags.find("#Backdrop #backdrop"), ["Backdrop"])
    }
    func testCleansTags() {
        XCTAssertEqual(Hashtags.clean(["  #Hiking ", "hiking", "Rocky   Mountains", " ", "#"]), ["Hiking", "Rocky Mountains"])
    }
}

final class HtmlTextTests: XCTestCase {
    func testEncodesSpecialCharacters() {
        XCTAssertEqual(HtmlText.encode("Tom & Jerry <3 \"hi\""), "Tom &amp; Jerry &lt;3 &quot;hi&quot;")
    }
    func testDecodesNamedAndNumericEntities() {
        XCTAssertEqual(HtmlText.decodeEntities("a &amp; b &lt; c &#39; &#xE9;"), "a & b < c ' é")
        XCTAssertEqual(HtmlText.decodeEntities("&unknown;"), "&unknown;")
    }
    func testEscapedTextRoundTripsForEditing() {
        let typed = "Sunset & hike <3\nSecond line"
        let stored = HtmlText.fromEditable(typed, raw: false, isHtml: true)
        XCTAssertEqual(stored, "Sunset &amp; hike &lt;3\nSecond line")
        let editable = HtmlText.toEditable(stored, isHtml: true)
        XCTAssertFalse(editable.raw)
        XCTAssertEqual(editable.text, typed)
    }
    func testMarkupIsEditedAsIs() {
        let stored = "<p>Hello <strong>there</strong></p>"
        let editable = HtmlText.toEditable(stored, isHtml: true)
        XCTAssertTrue(editable.raw)
        XCTAssertEqual(editable.text, stored)
        XCTAssertEqual(HtmlText.fromEditable(editable.text, raw: editable.raw, isHtml: true), stored)
    }
    func testPlainTextFormatsAreNotEncoded() {
        XCTAssertEqual(HtmlText.fromEditable("a & b", raw: false, isHtml: false), "a & b")
        XCTAssertEqual(HtmlText.toEditable("a &amp; b", isHtml: false).text, "a &amp; b")
        XCTAssertEqual(HtmlText.toPlainText("<3", isHtml: false), "<3")
    }
    func testDisplayTextRemovesMarkup() {
        XCTAssertEqual(HtmlText.toPlainText("<p>One &amp; two</p><p>Three</p>", isHtml: true), "One & two\nThree")
        XCTAssertEqual(HtmlText.toPlainText("Line one<br />line two", isHtml: true), "Line one\nline two")
        XCTAssertEqual(HtmlText.toPlainText("&lt;script&gt; stays text", isHtml: true), "<script> stays text")
    }
}

final class SiteAddressTests: XCTestCase {
    func testNormalizes() {
        XCTAssertEqual(SiteAddress.normalize(" example.com/ "), "https://example.com")
        XCTAssertEqual(SiteAddress.normalize("http://quicksketch.ddev.site:8080//"), "http://quicksketch.ddev.site:8080")
        XCTAssertNil(SiteAddress.normalize("  "))
        XCTAssertNil(SiteAddress.normalize("exa mple.com"))
    }
    func testSameSite() {
        let site = URL(string: "https://example.com")!
        XCTAssertTrue(SiteAddress.isSameSite(URL(string: "https://example.com:443/node/1")!, site: site))
        XCTAssertFalse(SiteAddress.isSameSite(URL(string: "http://example.com/node/1")!, site: site))
        XCTAssertFalse(SiteAddress.isSameSite(URL(string: "https://example.com.evil.net/")!, site: site))
    }
    func testFormatsSizes() {
        XCTAssertEqual(SiteAddress.formatSize(512), "512 bytes")
        XCTAssertEqual(SiteAddress.formatSize(2048), "2 KB")
        XCTAssertEqual(SiteAddress.formatSize(5 * 1024 * 1024 + 512 * 1024), "5.5 MB")
    }
}

final class IsoDatesTests: XCTestCase {
    func testFormatsWithOffset() {
        let date = IsoDates.parse("2026-10-28T00:30:00Z")!
        XCTAssertEqual(IsoDates.format(date, timeZone: TimeZone(secondsFromGMT: -6 * 3600)!), "2026-10-27T18:30:00-06:00")
    }
    func testParsesOffsetsAndFractions() {
        XCTAssertEqual(IsoDates.parse("2026-10-27T18:30:00-06:00"), IsoDates.parse("2026-10-28T00:30:00Z"))
        XCTAssertNotNil(IsoDates.parse("2026-10-27T18:30:00.250Z"))
        XCTAssertEqual(IsoDates.display("not a date"), "not a date")
    }
}
