import Foundation
import XCTest
@testable import MobyCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class PostRequestsTests: XCTestCase {
    let draft = PostDraft(description: "", date: "2026-10-27T18:30:00-06:00", location: nil,
                          media: [PostMediaItem(id: 7, alt: "A dog")], published: nil, tags: nil)

    func testCreateLeavesOutEmptyValues() {
        let body = PostRequests.create(clientId: "abc", draft: draft)
        XCTAssertEqual(body["client_id"] as? String, "abc")
        XCTAssertNil(body["description"])
        XCTAssertNil(body["location"])
        XCTAssertNil(body["status"])
        XCTAssertNil(body["tags"])
    }

    func testUpdateClearsDescriptionAndLocation() {
        let body = PostRequests.update(draft)
        XCTAssertEqual(body["description"] as? String, "")
        XCTAssertTrue(body["location"] is NSNull)
    }

    func testSendsStatusTagsAndCoordinatesTogether() {
        var d = draft
        d.published = false
        d.tags = ["hiking"]
        d.location = Location(name: "Boulder", latitude: 40.0, longitude: nil)
        let body = PostRequests.create(clientId: "x", draft: d)
        XCTAssertEqual(body["status"] as? String, "draft")
        XCTAssertEqual(body["tags"] as? [String], ["hiking"])
        let location = body["location"] as? [String: Any]
        XCTAssertEqual(location?["name"] as? String, "Boulder")
        XCTAssertNil(location?["latitude"], "Coordinates are only sent as a pair")
    }
}

final class VideoCompressionTests: XCTestCase {
    let mb: Int64 = 1024 * 1024

    func testUploadsSmallVideosAsTheyAre() {
        XCTAssertEqual(VideoCompression.decide(size: 50 * mb, info: .init(duration: 30, width: 1920, height: 1080), maxSize: 100 * mb), .uploadOriginal)
    }
    func testCompressesTooLargeVideos() {
        guard case .compress(let plan) = VideoCompression.decide(size: 300 * mb, info: .init(duration: 120, width: 3840, height: 2160), maxSize: 100 * mb) else {
            return XCTFail("Expected compression")
        }
        XCTAssertEqual(plan.tier, .p1080)
        XCTAssertEqual(plan.width, 1920)
        XCTAssertEqual(plan.height, 1080)
        XCTAssertLessThanOrEqual(plan.estimatedSize, 100 * mb)
    }
    func testRejectsWhenNothingWouldFit() {
        XCTAssertEqual(VideoCompression.decide(size: 900 * mb, info: .init(duration: 3600, width: 1920, height: 1080), maxSize: 100 * mb),
                       .reject(triedCompressing: true))
        XCTAssertEqual(VideoCompression.decide(size: 900 * mb, info: nil, maxSize: 100 * mb), .reject(triedCompressing: false))
    }
    func testOffersCompressionForLargeVideosThatFit() {
        guard case .offer = VideoCompression.decide(size: 400 * mb, info: .init(duration: 60, width: 3840, height: 2160), maxSize: 1024 * mb) else {
            return XCTFail("Expected an offer")
        }
    }
    func testOutputSizesAreEvenAndPortraitAware() {
        XCTAssertEqual(VideoCompression.outputSize(width: 1080, height: 1920, shortSide: 720).0, 720)
        XCTAssertEqual(VideoCompression.outputSize(width: 1080, height: 1920, shortSide: 720).1, 1280)
        XCTAssertEqual(VideoCompression.outputSize(width: 641, height: 479, shortSide: 720).0, 640)
    }
    func testSmallVideosOnlyTry720p() {
        let plan = VideoCompression.plan(.init(duration: 60, width: 1280, height: 720), maxSize: 20 * mb)
        XCTAssertEqual(plan?.tier, .p720)
    }
}

final class MediaRulesTests: XCTestCase {
    func discovery(images: [String] = ["jpg", "png"], videos: [String] = ["mp4", "mov"]) throws -> Discovery {
        let json = """
        {"api_version":1,"site":{"name":"S","url":"https://s"},
         "limits":{"max_upload_size":1000,"max_media_per_post":4},
         "media":{"image":{"extensions":\(images),"max_size":800},"video":{"extensions":\(videos),"max_size":5000}}}
        """
        return try JSONDecoder().decode(Discovery.self, from: Data(json.utf8))
    }

    func testDefaultsForOlderSites() throws {
        let d = try discovery()
        XCTAssertEqual(d.limits.maxAltLength, 2000)
        XCTAssertEqual(d.limits.maxTagsPerPost, 50)
        XCTAssertFalse(d.features.tags)
        XCTAssertFalse(d.description.html)
        XCTAssertEqual(d.description.tags, [])
        XCTAssertFalse(d.isUsable, "No auth mechanism")
    }
    func testDescriptionTags() throws {
        let json = """
        {"api_version":1,"site":{"name":"S","url":"https://s"},
         "limits":{"max_upload_size":1000,"max_media_per_post":4},
         "media":{"image":{"extensions":["jpg"],"max_size":800},"video":{"extensions":[],"max_size":5000}},
         "description":{"format":"filtered_html","html":true,"tags":["p","strong","a"]}}
        """
        let d = try JSONDecoder().decode(Discovery.self, from: Data(json.utf8))
        XCTAssertEqual(d.description.tags, ["p", "strong", "a"])
        XCTAssertEqual(d.description.richTags.styles, [.bold])
        let plain = DescriptionInfo(html: false, tags: ["strong"])
        XCTAssertFalse(plain.richTags.offersFormatting, "No formatting unless descriptions are HTML")
    }
    func testDisplayOrder() throws {
        XCTAssertEqual(try discovery().display.parts, ["date", "media", "description", "location"], "Older sites get the default")
        let info = try JSONDecoder().decode(DisplayInfo.self, from: Data(#"{"order":["date","description","location","media"]}"#.utf8))
        XCTAssertEqual(info.parts, ["date", "description", "location", "media"])
        XCTAssertEqual(DisplayInfo(order: ["description", "tags", "media"]).parts, ["description", "media", "date", "location"])
    }
    func testNamesFilesAfterTheirType() throws {
        let result = MediaRules.check(originalName: "IMG_1.JPEG", mimeType: "image/jpeg", preferredExtension: "jpeg", size: 10, discovery: try discovery())
        XCTAssertEqual(try result.get().filename, "IMG_1.jpg")
    }
    func testConvertsHeic() throws {
        let result = MediaRules.check(originalName: "IMG_2.HEIC", mimeType: "image/heic", preferredExtension: "heic", size: 99999, discovery: try discovery())
        XCTAssertEqual(try result.get(), .init(type: "image", filename: "IMG_2.jpg", convertToJpeg: true))
    }
    func testRejectsLargePhotosAndOtherTypes() throws {
        let d = try discovery()
        if case .success = MediaRules.check(originalName: "a.png", mimeType: "image/png", preferredExtension: "png", size: 2000, discovery: d) { XCTFail() }
        if case .success = MediaRules.check(originalName: "a.png", mimeType: "image/png", preferredExtension: "png", size: 900, discovery: d) {
            XCTFail("Photos are limited by media.image.max_size, not max_upload_size")
        }
        if case .success = MediaRules.check(originalName: "a.pdf", mimeType: "application/pdf", preferredExtension: "pdf", size: 1, discovery: d) { XCTFail() }
        if case .success = MediaRules.check(originalName: "a.webm", mimeType: "video/webm", preferredExtension: "webm", size: 1, discovery: d) { XCTFail() }
    }
}

/// A transport that records requests and replies with canned responses.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    var replies: [(Int, String)] = []
    /// For the next reply: the URL it came from after redirects, and headers.
    var replyURL: URL?
    var replyHeaders: [String: String]?
    /// Whether each request asked to follow redirects.
    var followed: [Bool] = []
    func send(_ request: URLRequest, bodyFile: URL?, followRedirects: Bool,
              progress: (@Sendable (Double) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        followed.append(followRedirects)
        let (status, body) = replies.isEmpty ? (200, "{}") : replies.removeFirst()
        defer { replyURL = nil; replyHeaders = nil }
        return (Data(body.utf8), HTTPURLResponse(url: replyURL ?? request.url!, statusCode: status, httpVersion: nil, headerFields: replyHeaders)!)
    }
}

final class MobyAPITests: XCTestCase {
    func testSendsTokenAndParsesErrors() async throws {
        let transport = FakeTransport()
        transport.replies = [(422, #"{"error":{"code":"validation_failed","message":"Nope","field":"description"}}"#)]
        let api = MobyAPI(siteURL: "https://example.com/", transport: transport, token: { "t0k" })
        do {
            _ = try await api.getPost(5)
            XCTFail("Expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error.code, "validation_failed")
            XCTAssertEqual(error.field, "description")
        }
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://example.com/api/moby/posts/5?api=2")
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer t0k")
    }
    func testCarouselTakesTheFirstItemsShapeWithinLimits() throws {
        func media(_ json: String) throws -> Media {
            try JSONDecoder().decode(Media.self, from: Data(#"{"id":1,"status":"attached","filename":"f","mime_type":"image/jpeg","size":1,"url":"u","#.utf8 + Data(json.utf8)))
        }
        let landscape = try media(#""width":1600,"height":1200}"#)
        let portrait = try media(#""width":1080,"height":1920}"#)
        let panorama = try media(#""width":4000,"height":1000}"#)
        let thumbnailOnly = try media(#""thumbnail":{"url":"t","width":480,"height":360}}"#)
        let unknown = try media("}")
        XCTAssertEqual([landscape, portrait].carouselAspectRatio, 4.0 / 3.0, accuracy: 0.001)
        // Tall and wide items are limited to 4:5 and 1.91:1.
        XCTAssertEqual([portrait, landscape].carouselAspectRatio, 0.8, accuracy: 0.001)
        XCTAssertEqual([panorama].carouselAspectRatio, 1.91, accuracy: 0.001)
        // A video's thumbnail gives its shape when the video's own isn't known.
        XCTAssertEqual([thumbnailOnly].carouselAspectRatio, 4.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual([unknown, landscape].carouselAspectRatio, 1)
        XCTAssertEqual([Media]().carouselAspectRatio, 1)
    }
    func testParsesAuthMechanisms() throws {
        let json = """
        {"api_version":2,"site":{"name":"S","url":"u"},
         "auth_mechanisms":[
          {"mechanism":"password","label":"Username and password","description":null,"submit_label":"Log in","fields":[]},
          {"mechanism":"email","label":"Email a login link","description":"We'll email you a link.","submit_label":"Email me a login link",
           "fields":[{"name":"email","label":"Email address","type":"email","required":true,"placeholder":"name@example.com"}]}],
         "limits":{"max_upload_size":1,"max_media_per_post":1},
         "media":{"image":{"extensions":[],"max_size":1},"video":{"extensions":[],"max_size":1}}}
        """
        let d = try JSONDecoder().decode(Discovery.self, from: Data(json.utf8))
        XCTAssertEqual(d.authMechanisms.map(\.mechanism), ["password", "email"])
        XCTAssertEqual(d.authMechanisms[1].submitLabel, "Email me a login link")
        XCTAssertEqual(d.authMechanisms[1].description, "We'll email you a link.")
        XCTAssertNil(d.authMechanisms[0].description)
        XCTAssertEqual(d.authMechanisms[1].fields[0].placeholder, "name@example.com")
        XCTAssertTrue(d.isUsable)
    }
    func testSitesWithoutAuthMechanismsAreNotUsable() throws {
        let json = """
        {"site":{"name":"S","url":"u"},
         "limits":{"max_upload_size":1,"max_media_per_post":1},
         "media":{"image":{"extensions":[],"max_size":1},"video":{"extensions":[],"max_size":1}}}
        """
        let d = try JSONDecoder().decode(Discovery.self, from: Data(json.utf8))
        XCTAssertTrue(d.authMechanisms.isEmpty)
        XCTAssertFalse(d.isUsable)
    }
    func testStartsAndContinuesALoginWithSteps() async throws {
        let transport = FakeTransport()
        transport.replies = [
            (202, #"{"step":{"request_id":"req_1","title":"Check your email","description":"Enter the code.","submit_label":"Log in","fields":[{"name":"code","label":"6-digit code","type":"number","required":true,"placeholder":null}],"expires_in":900}}"#),
            (201, #"{"token":"moby_abc","token_type":"Bearer","user":{"id":1,"name":"nate","url":"u","permissions":{"create":true,"publish":true}}}"#),
        ]
        let api = MobyAPI(siteURL: "https://e.com", transport: transport)
        guard case .step(let step) = try await api.login(mechanism: "email", credentials: ["email": "nate@example.com"], deviceName: "iPhone") else {
            return XCTFail("Expected a login step")
        }
        XCTAssertEqual(step.requestId, "req_1")
        XCTAssertEqual(step.title, "Check your email")
        XCTAssertEqual(step.description, "Enter the code.")
        XCTAssertEqual(step.submitLabel, "Log in")
        XCTAssertEqual(step.fields.map(\.type), ["number"])
        let started = try JSONSerialization.jsonObject(with: transport.requests[0].httpBody!) as? [String: String]
        XCTAssertEqual(started, ["mechanism": "email", "email": "nate@example.com", "device_name": "iPhone"])

        guard case .loggedIn(let response) = try await api.login(mechanism: "email", credentials: ["code": "012345"], deviceName: "iPhone", requestId: step.requestId) else {
            return XCTFail("Expected a token")
        }
        XCTAssertEqual(response.token, "moby_abc")
        XCTAssertEqual(transport.requests[1].url?.absoluteString, "https://e.com/api/moby/auth/token?api=2")
        let sent = try JSONSerialization.jsonObject(with: transport.requests[1].httpBody!) as? [String: String]
        XCTAssertEqual(sent, ["mechanism": "email", "request_id": "req_1", "code": "012345", "device_name": "iPhone"])
    }
    func testRestartingErrorsSayToStartOver() async throws {
        let transport = FakeTransport()
        transport.replies = [
            (401, #"{"error":{"code":"too_many_attempts","message":"Invalid email code. Please log in again.","field":"code","restart":true}}"#),
            (401, #"{"error":{"code":"invalid_code","message":"That code isn't right.","field":"code"}}"#),
        ]
        let api = MobyAPI(siteURL: "https://e.com", transport: transport)
        for expected in [true, false] {
            do {
                _ = try await api.login(mechanism: "email", credentials: ["code": "000000"], deviceName: "d", requestId: "req_1")
                XCTFail("Expected an error")
            } catch let error as APIError {
                XCTAssertEqual(error.restart, expected)
                XCTAssertEqual(error.field, "code")
            }
        }
    }
    func testLoginSendsTheMechanism() async throws {
        let transport = FakeTransport()
        transport.replies = [(201, #"{"token":"t","token_type":"Bearer","user":{"id":1,"name":"n","url":"u","permissions":{"create":true,"publish":true}}}"#)]
        _ = try await MobyAPI(siteURL: "https://e.com", transport: transport).login(mechanism: "password", credentials: ["username": "n"], deviceName: "d")
        let body = try JSONSerialization.jsonObject(with: transport.requests[0].httpBody!) as? [String: String]
        XCTAssertEqual(body, ["mechanism": "password", "username": "n", "device_name": "d"])
    }
    func testUnexpectedErrorsGetAGenericMessage() async throws {
        let transport = FakeTransport()
        transport.replies = [(500, "<html>")]
        let api = MobyAPI(siteURL: "https://example.com", transport: transport)
        do { _ = try await api.me(); XCTFail() } catch let error as APIError {
            XCTAssertEqual(error.code, "http_500")
            XCTAssertEqual(error.message, "The site returned an unexpected error (500).")
        }
    }
    func testEncodesTagSearches() async throws {
        let transport = FakeTransport()
        transport.replies = [(200, #"{"tags":["Rock & Roll"]}"#)]
        let tags = try await MobyAPI(siteURL: "https://e.com", transport: transport).suggestTags("rock & r")
        XCTAssertEqual(tags, ["Rock & Roll"])
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://e.com/api/moby/tags?search=rock%20%26%20r&limit=8&api=2")
    }
    func testDiscoversFromMeta() async throws {
        let transport = FakeTransport()
        transport.replies = [(200, """
        {"api_version":1,"site":{"name":"S","url":"u"},"setup_issues":[],
         "limits":{"max_upload_size":3000,"max_media_per_post":4},
         "media":{"image":{"extensions":["jpg"],"max_size":1000},"video":{"extensions":["mp4"],"max_size":2000}}}
        """)]
        let discovery = try await MobyAPI(siteURL: "https://e.com", transport: transport).discover()
        XCTAssertEqual(transport.requests[0].url?.absoluteString, "https://e.com/api/moby/meta?api=2")
        XCTAssertEqual(discovery.media.image.maxSize, 1000)
        XCTAssertEqual(discovery.media.video.maxSize, 2000)
    }
    static let minimalDiscovery = """
    {"api_version":2,"site":{"name":"S","url":"u"},
     "limits":{"max_upload_size":3000,"max_media_per_post":4},
     "media":{"image":{"extensions":["jpg"],"max_size":1000},"video":{"extensions":["mp4"],"max_size":2000}}}
    """
    func testDiscoverSiteFindsTheAddressAfterARedirect() async throws {
        let transport = FakeTransport()
        transport.replies = [(200, Self.minimalDiscovery)]
        // URLSession followed example.com's redirect to www.example.com.
        transport.replyURL = URL(string: "https://www.example.com/api/moby/meta?api=2")
        let found = try await MobyAPI(siteURL: "https://example.com", transport: transport).discoverSite(followRedirects: true)
        XCTAssertEqual(transport.followed, [true])
        XCTAssertEqual(found.siteURL, "https://www.example.com")
        XCTAssertEqual(found.discovery.site.name, "S")
    }
    func testDiscoverSiteKeepsTheAddressWithoutARedirect() async throws {
        let transport = FakeTransport()
        transport.replies = [(200, Self.minimalDiscovery)]
        let found = try await MobyAPI(siteURL: "https://example.com/", transport: transport).discoverSite(followRedirects: true)
        XCTAssertEqual(found.siteURL, "https://example.com")
    }
    func testASavedSiteDoesNotFollowARedirect() async throws {
        // Logging in to a saved site again: a redirect added since could
        // otherwise move its login to another server.
        let transport = FakeTransport()
        transport.replies = [(301, "")]
        transport.replyHeaders = ["Location": "https://evil.example/api/moby/meta?api=2"]
        do {
            _ = try await MobyAPI(siteURL: "https://example.com", transport: transport).discoverSite(followRedirects: false)
            XCTFail("Expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error.code, "redirected")
            XCTAssertEqual(error.message, "This site has moved to evil.example. Add the site again using that address.")
        }
        XCTAssertEqual(transport.followed, [false])
    }
    func testOtherRequestsDoNotFollowRedirects() async throws {
        let transport = FakeTransport()
        transport.replies = [(302, ""), (200, #"{"tags":[]}"#), (200, "{}")]
        let api = MobyAPI(siteURL: "https://example.com", transport: transport, token: { "t0k" })
        _ = try? await api.listPosts()
        _ = try await api.suggestTags("a")
        _ = try? await api.discover()
        XCTAssertEqual(transport.followed, [false, false, false])
    }
    func testARedirectedLoginNamesTheNewAddress() async throws {
        // The app's transport doesn't follow redirects for POST, so the
        // redirect itself is the response.
        let transport = FakeTransport()
        transport.replies = [(301, "")]
        transport.replyHeaders = ["Location": "https://www.example.com/api/moby/auth/token?api=2"]
        do {
            _ = try await MobyAPI(siteURL: "https://example.com", transport: transport)
                .login(mechanism: "password", credentials: ["username": "Tim Erickson", "password": "secret"], deviceName: "iPhone")
            XCTFail("Expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error.code, "redirected")
            XCTAssertEqual(error.message, "This site has moved to www.example.com. Add the site again using that address.")
        }
    }
}
