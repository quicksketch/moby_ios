import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends HTTP requests. The app uses URLSession; tests use a fake.
public protocol HTTPTransport: Sendable {
    /// Sends a request, with its body read from `bodyFile` if given, reporting
    /// the fraction of the body sent.
    ///
    /// Redirects are followed only if `followRedirects` is true, and never
    /// from HTTPS to HTTP. Otherwise the redirect is returned as the response.
    func send(_ request: URLRequest, bodyFile: URL?, followRedirects: Bool,
              progress: (@Sendable (Double) -> Void)?) async throws -> (Data, HTTPURLResponse)
}

extension HTTPTransport {
    /// Sends a request without following redirects.
    func send(_ request: URLRequest, bodyFile: URL?, progress: (@Sendable (Double) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        try await send(request, bodyFile: bodyFile, followRedirects: false, progress: progress)
    }
}

/// A file to upload. It is streamed from disk, never held in memory.
public struct UploadFile: Sendable {
    public var url: URL
    public var filename: String
    public var mimeType: String
    public init(url: URL, filename: String, mimeType: String) {
        self.url = url
        self.filename = filename
        self.mimeType = mimeType
    }
}

/// An encoded image to upload as a video's thumbnail.
public struct ThumbnailImage: Sendable {
    public var filename: String
    public var mimeType: String
    public var data: Data
    public init(filename: String, mimeType: String, data: Data) {
        self.filename = filename
        self.mimeType = mimeType
        self.data = data
    }
}

/// A client for one site's Moby API. See SPECIFICATIONS.md section 2.
public struct MobyAPI: Sendable {
    public let baseURL: URL
    private let transport: HTTPTransport
    private let token: @Sendable () -> String?

    /// - Parameters:
    ///   - siteURL: The site's base URL, such as "https://example.com".
    ///   - token: Returns the current API token, or nil when logged out.
    public init(siteURL: String, transport: HTTPTransport, token: @escaping @Sendable () -> String? = { nil }) {
        var url = siteURL
        while url.hasSuffix("/") { url.removeLast() }
        baseURL = URL(string: url + "/api/moby")!
        self.transport = transport
        self.token = token
    }

    public func discover() async throws -> Discovery { try await get("/meta") }

    /// Loads discovery for the login screen, and finds the site's address.
    ///
    /// - Parameter followRedirects: Whether to follow redirects, such as from
    ///   example.com to www.example.com, and use the address they lead to.
    ///   Only for a site being added, whose address the user just typed and
    ///   is shown. Never for a saved site: a redirect added later could
    ///   otherwise move its login to another server without the user knowing.
    ///   No other request follows redirects, so credentials and the token are
    ///   only ever sent to the site's saved address.
    public func discoverSite(followRedirects: Bool) async throws -> SiteDiscovery {
        let (data, response) = try await transport.send(request("GET", "/meta"), bodyFile: nil, followRedirects: followRedirects, progress: nil)
        let discovery: Discovery = try decode(data, response)
        // The redirected URL ends with the same path, after the site's address.
        let base = String(baseURL.absoluteString.dropLast("/api/moby".count))
        var siteURL = base
        if let url = response.url?.absoluteString, let end = url.range(of: "/api/moby/meta"), end.lowerBound > url.startIndex {
            siteURL = String(url[..<end.lowerBound])
        }
        return SiteDiscovery(siteURL: siteURL, discovery: discovery)
    }

    /// Logs in with a mechanism's credentials, or sends a later step of a
    /// login. Some mechanisms answer with another step instead of a token.
    ///
    /// - Parameters:
    ///   - mechanism: The mechanism's name, from `Discovery.authMechanisms`.
    ///   - requestId: For a later step, its `LoginStep.requestId`.
    public func login(mechanism: String, credentials: [String: String], deviceName: String, requestId: String? = nil) async throws -> LoginResult {
        var body: [String: Any] = credentials
        body["mechanism"] = mechanism
        if let requestId { body["request_id"] = requestId }
        body["device_name"] = deviceName
        return try await send("POST", "/auth/token", json: body)
    }

    public func logout() async throws { _ = try await raw("DELETE", "/auth/token") }

    public func me() async throws -> User { try await get("/me") }

    public func listPosts(page: Int = 0, limit: Int = 20) async throws -> PostList {
        try await get("/posts?page=\(page)&limit=\(limit)")
    }

    public func getPost(_ id: Int64) async throws -> Post { try await get("/posts/\(id)") }

    public func createPost(_ body: [String: Any]) async throws -> Post { try await send("POST", "/posts", json: body) }

    public func updatePost(_ id: Int64, _ body: [String: Any]) async throws -> Post { try await send("PATCH", "/posts/\(id)", json: body) }

    public func deletePost(_ id: Int64) async throws { _ = try await raw("DELETE", "/posts/\(id)") }

    public func deleteMedia(_ id: Int64) async throws { _ = try await raw("DELETE", "/media/\(id)") }

    /// Tags starting with or containing the search, most used first.
    public func suggestTags(_ search: String, limit: Int = 8) async throws -> [String] {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=#")
        let query = search.addingPercentEncoding(withAllowedCharacters: allowed) ?? search
        let result: TagSuggestions = try await get("/tags?search=\(query)&limit=\(limit)")
        return result.tags
    }

    /// Uploads a photo or video, streaming it from disk.
    ///
    /// - Parameter thumbnail: For videos, an image to use as the thumbnail, if
    ///   the site stores them.
    public func uploadMedia(_ file: UploadFile, alt: String? = nil, thumbnail: ThumbnailImage? = nil,
                            progress: (@Sendable (Double) -> Void)? = nil) async throws -> Media {
        let boundary = "moby-\(UUID().uuidString)"
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: body) }
        try Multipart.write(to: body, boundary: boundary, file: file, alt: alt, thumbnail: thumbnail)
        var request = request("POST", "/media")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await transport.send(request, bodyFile: body, progress: progress)
        return try decode(data, response)
    }

    // MARK: - Requests

    func request(_ method: String, _ path: String) -> URLRequest {
        // Every request says which API version the app is built for.
        let versioned = path + (path.contains("?") ? "&" : "?") + "api=\(ApiVersion.current)"
        var request = URLRequest(url: URL(string: baseURL.absoluteString + versioned)!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = token() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let (data, response) = try await transport.send(request("GET", path), bodyFile: nil, progress: nil)
        return try decode(data, response)
    }

    private func send<T: Decodable>(_ method: String, _ path: String, json: [String: Any]) async throws -> T {
        var request = request(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (data, response) = try await transport.send(request, bodyFile: nil, progress: nil)
        return try decode(data, response)
    }

    private func raw(_ method: String, _ path: String) async throws -> Data {
        let (data, response) = try await transport.send(request(method, path), bodyFile: nil, progress: nil)
        try check(data, response)
        return data
    }

    private func decode<T: Decodable>(_ data: Data, _ response: HTTPURLResponse) throws -> T {
        try check(data, response)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func check(_ data: Data, _ response: HTTPURLResponse) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        if (300..<400).contains(response.statusCode) {
            throw redirectError(response)
        }
        if let body = try? JSONDecoder().decode(ErrorBody.self, from: data) {
            throw APIError(status: response.statusCode, code: body.error.code, message: body.error.message, field: body.error.field,
                           restart: body.error.restart ?? false)
        }
        throw APIError(status: response.statusCode, code: "http_\(response.statusCode)",
                       message: "The site returned an unexpected error (\(response.statusCode)).")
    }
}

/// The error for a redirect the transport didn't follow, which it only does
/// when adding a site (see `MobyAPI.discoverSite`). Names the site's new
/// address if it can, so the user can add the site again knowingly.
func redirectError(_ response: HTTPURLResponse) -> APIError {
    var message = "The site redirected the request to another address. Check the site's address and add it again."
    if let location = response.value(forHTTPHeaderField: "Location"),
       let target = URL(string: location, relativeTo: response.url)?.absoluteString,
       let end = target.range(of: "/api/moby/"), end.lowerBound > target.startIndex {
        var address = String(target[..<end.lowerBound])
        for scheme in ["https://", "http://"] where address.hasPrefix(scheme) {
            address.removeFirst(scheme.count)
        }
        message = "This site has moved to \(address). Add the site again using that address."
    }
    return APIError(status: response.statusCode, code: "redirected", message: message)
}

/// A message for the user describing why a request failed. See
/// SPECIFICATIONS.md section 12.
public func userMessage(for error: Error) -> String {
    switch error {
    case let error as APIError: return error.message
    case is DecodingError: return "The site's response was not understood. Is this a Moby site?"
    case is URLError: return "Couldn't reach the site. Check the address and your connection."
    default:
        let message = (error as? LocalizedError)?.errorDescription
        return message ?? "Something went wrong."
    }
}

enum Multipart {
    /// Writes a multipart/form-data body to a file, copying the upload in
    /// chunks so large videos are never held in memory.
    static func write(to url: URL, boundary: String, file: UploadFile, alt: String?, thumbnail: ThumbnailImage?) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        func text(_ s: String) throws { try out.write(contentsOf: Data(s.utf8)) }
        func header(_ name: String, filename: String? = nil, type: String? = nil) throws {
            try text("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"")
            if let filename { try text("; filename=\"\(filename.replacingOccurrences(of: "\"", with: "_"))\"") }
            try text("\r\n")
            if let type { try text("Content-Type: \(type)\r\n") }
            try text("\r\n")
        }
        try header("file", filename: file.filename, type: file.mimeType)
        let input = try FileHandle(forReadingFrom: file.url)
        defer { try? input.close() }
        while let chunk = try input.read(upToCount: 1 << 20), !chunk.isEmpty {
            try out.write(contentsOf: chunk)
        }
        try text("\r\n")
        if let alt, !alt.trimmingCharacters(in: .whitespaces).isEmpty {
            try header("alt")
            try text(alt + "\r\n")
        }
        if let thumbnail {
            try header("thumbnail", filename: thumbnail.filename, type: thumbnail.mimeType)
            try out.write(contentsOf: thumbnail.data)
            try text("\r\n")
        }
        try text("--\(boundary)--\r\n")
    }
}
