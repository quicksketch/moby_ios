import Foundation
import XCTest
@testable import MobyCore

/// The same cases as the Android app's ApiVersionTest.
final class ApiVersionTests: XCTestCase {
    let changes = [
        ApiVersion.Change(version: 2, label: "Tags", fallback: "Hides tags"),
        ApiVersion.Change(version: 3, label: nil, fallback: "Uses the old request"),
        ApiVersion.Change(version: 4, label: "Post order", fallback: "Uses the default order"),
    ]

    func of(_ siteVersion: Int?, siteMin: Int = 1, appVersion: Int = 4, minSite: Int = 1) -> Compatibility {
        .of(siteVersion.map { ApiInfo(version: $0, minVersion: siteMin) }, appVersion: appVersion, minSite: minSite, changes: changes)
    }

    func testSameOrNewerSitesAreCurrent() {
        XCTAssertEqual(of(4), .current)
        XCTAssertEqual(of(9), .current)
    }

    func testOlderSitesListTheChangesUsersWouldNotice() {
        XCTAssertEqual(of(1), .behind(siteVersion: 1, missing: ["Tags", "Post order"]))
        XCTAssertEqual(of(2), .behind(siteVersion: 2, missing: ["Post order"]))
        XCTAssertEqual(of(3), .behind(siteVersion: 3, missing: ["Post order"]))
        // Only an unnoticeable change missing: behind, with nothing to show.
        XCTAssertEqual(of(2, appVersion: 3), .behind(siteVersion: 2, missing: []))
    }

    func testSitesFromBeforeVersioningAreVersionOne() {
        XCTAssertEqual(of(nil), .behind(siteVersion: 1, missing: ["Tags", "Post order"]))
    }

    func testTooOldEitherWayIsUnsupported() {
        XCTAssertEqual(of(1, minSite: 2), .siteTooOld)
        XCTAssertEqual(of(9, siteMin: 5), .appTooOld)
        XCTAssertTrue(of(9, siteMin: 5).isUnsupported)
    }

    func testParsesTheSitesVersions() throws {
        let json = """
        {"api_version":3,"api_min_version":2,"module":{"name":"moby","platform":"backdrop","version":null},
         "site":{"name":"S","url":"u"},
         "limits":{"max_upload_size":1,"max_media_per_post":1},
         "media":{"image":{"extensions":[],"max_size":1},"video":{"extensions":[],"max_size":1}}}
        """
        let discovery = try JSONDecoder().decode(Discovery.self, from: Data(json.utf8))
        XCTAssertEqual(discovery.api, ApiInfo(version: 3, minVersion: 2))
        XCTAssertEqual(discovery.module?.platform, "backdrop")
        XCTAssertTrue(discovery.supports(3))
        XCTAssertFalse(discovery.supports(4))
    }
}
