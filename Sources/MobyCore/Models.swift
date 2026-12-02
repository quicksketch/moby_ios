import Foundation

// Models for the Moby REST API. See moby_docs/API.md for the meaning of each
// property, and moby_docs/SPECIFICATIONS.md section 2 for the defaults used
// when older sites leave a property out.

public struct Discovery: Decodable, Sendable {
    /// The API versions the site serves, from the root "api_version" and
    /// "api_min_version" properties. Nil on sites from before versioning.
    public var api: ApiInfo?
    /// The site's module, for showing and support.
    public var module: ModuleInfo?
    public var site: SiteInfo
    public var setupIssues: [SetupIssue]
    /// Every mechanism the app can log in with, the default first.
    public var authMechanisms: [AuthInfo]
    public var limits: Limits
    public var media: MediaTypes
    public var description: DescriptionInfo
    public var features: Features
    /// How the site orders a post's parts. Missing from older sites.
    public var display: DisplayInfo

    enum CodingKeys: String, CodingKey {
        case apiVersion = "api_version", apiMinVersion = "api_min_version", module, site, setupIssues = "setup_issues", authMechanisms = "auth_mechanisms", limits, media, description, features, display
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        api = try c.decodeIfPresent(Int.self, forKey: .apiVersion).map {
            ApiInfo(version: $0, minVersion: try c.decodeIfPresent(Int.self, forKey: .apiMinVersion) ?? 1)
        }
        module = try c.decodeIfPresent(ModuleInfo.self, forKey: .module)
        site = try c.decode(SiteInfo.self, forKey: .site)
        setupIssues = try c.decodeIfPresent([SetupIssue].self, forKey: .setupIssues) ?? []
        authMechanisms = try c.decodeIfPresent([AuthInfo].self, forKey: .authMechanisms) ?? []
        limits = try c.decode(Limits.self, forKey: .limits)
        media = try c.decode(MediaTypes.self, forKey: .media)
        description = try c.decodeIfPresent(DescriptionInfo.self, forKey: .description) ?? DescriptionInfo()
        features = try c.decodeIfPresent(Features.self, forKey: .features) ?? Features()
        display = try c.decodeIfPresent(DisplayInfo.self, forKey: .display) ?? DisplayInfo()
    }

    /// Whether the app can log in to and post to the site.
    /// A site without a content type lists the `not_configured` error.
    public var isUsable: Bool { !authMechanisms.isEmpty && !setupIssues.contains { $0.isError } }
}

/// The API versions a site serves: the newest it implements, and the oldest it
/// still answers.
public struct ApiInfo: Sendable, Equatable {
    public var version: Int
    public var minVersion: Int
    public init(version: Int, minVersion: Int) {
        self.version = version
        self.minVersion = minVersion
    }
}

/// The site's Moby module. Apps never compare its version.
public struct ModuleInfo: Decodable, Sendable {
    public var name: String
    public var platform: String?
    public var version: String?
}

public struct SiteInfo: Codable, Sendable, Equatable {
    public var name: String
    public var url: String
    /// Missing from sites with older versions of the module.
    public var favicon: String?
}

public struct SetupIssue: Decodable, Sendable, Hashable {
    public var code: String
    public var severity: String
    public var message: String
    /// Whether the issue stops posting from the app, rather than limiting it.
    public var isError: Bool { severity == "error" }
}

public struct AuthInfo: Decodable, Sendable {
    public var mechanism: String
    public var label: String
    public var fields: [AuthField]
    public var passwordResetUrl: String?
    /// A sentence to show above the fields.
    public var description: String?
    /// The submit button's label. The app uses "Log in" without one.
    public var submitLabel: String?

    enum CodingKeys: String, CodingKey {
        case mechanism, label, fields, passwordResetUrl = "password_reset_url", description, submitLabel = "submit_label"
    }
}

public struct AuthField: Decodable, Sendable, Hashable {
    public var name: String
    public var label: String
    public var type: String
    public var required: Bool
    /// Example text shown in the empty field, such as "name@example.com".
    public var placeholder: String?

    enum CodingKeys: String, CodingKey { case name, label, type, required, placeholder }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        label = try c.decode(String.self, forKey: .label)
        type = try c.decode(String.self, forKey: .type)
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? true
        placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder)
    }
}

public struct Limits: Decodable, Sendable {
    /// The most bytes a single request may carry.
    public var maxUploadSize: Int64
    public var maxMediaPerPost: Int
    public var maxDescriptionLength: Int?
    public var maxAltLength: Int
    public var maxTagsPerPost: Int
    public var maxTagLength: Int

    enum CodingKeys: String, CodingKey {
        case maxUploadSize = "max_upload_size", maxMediaPerPost = "max_media_per_post"
        case maxDescriptionLength = "max_description_length", maxAltLength = "max_alt_length"
        case maxTagsPerPost = "max_tags_per_post", maxTagLength = "max_tag_length"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        maxUploadSize = try c.decode(Int64.self, forKey: .maxUploadSize)
        maxMediaPerPost = try c.decode(Int.self, forKey: .maxMediaPerPost)
        maxDescriptionLength = try c.decodeIfPresent(Int.self, forKey: .maxDescriptionLength)
        maxAltLength = try c.decodeIfPresent(Int.self, forKey: .maxAltLength) ?? 2000
        maxTagsPerPost = try c.decodeIfPresent(Int.self, forKey: .maxTagsPerPost) ?? 50
        maxTagLength = try c.decodeIfPresent(Int.self, forKey: .maxTagLength) ?? 255
    }
}

public struct MediaTypes: Decodable, Sendable {
    public var image: ImageTypeInfo
    public var video: VideoTypeInfo
}

public struct ImageTypeInfo: Decodable, Sendable {
    public var extensions: [String]
    /// The most bytes a photo or a video's thumbnail may have.
    public var maxSize: Int64
    enum CodingKeys: String, CodingKey { case extensions, maxSize = "max_size" }
}

public struct VideoTypeInfo: Decodable, Sendable {
    public var extensions: [String]
    /// The most bytes a video may have.
    public var maxSize: Int64
    /// How to send video thumbnails, or nil if the site doesn't store them.
    public var thumbnail: ThumbnailInfo?
    enum CodingKeys: String, CodingKey { case extensions, maxSize = "max_size", thumbnail }
}

/// Thumbnails may be at most `ImageTypeInfo.maxSize` bytes.
public struct ThumbnailInfo: Decodable, Sendable {
    public var extensions: [String]
}

public struct DescriptionInfo: Decodable, Sendable {
    public var format: String?
    public var html: Bool
    /// The formatting tags the site keeps. See SPECIFICATIONS.md section 8.
    public var tags: [String]
    public init(format: String? = nil, html: Bool = false, tags: [String] = []) {
        self.format = format
        self.html = html
        self.tags = tags
    }
    /// The site's formatting, none unless descriptions are HTML.
    public var richTags: RichTags { RichTags(html ? tags : []) }
    enum CodingKeys: String, CodingKey { case format, html, tags }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(String.self, forKey: .format)
        html = try c.decodeIfPresent(Bool.self, forKey: .html) ?? false
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

/// How posts show their parts on the site.
public struct DisplayInfo: Decodable, Sendable {
    public static let defaultOrder = ["date", "media", "description", "location"]

    /// "date", "media", "description" and "location", in the order the site
    /// shows them, so the app's list of posts matches.
    public var order: [String]

    public init(order: [String] = DisplayInfo.defaultOrder) { self.order = order }

    /// The order with any unknown parts left out and missing parts added.
    public var parts: [String] {
        var result: [String] = []
        for part in order + Self.defaultOrder where Self.defaultOrder.contains(part) && !result.contains(part) {
            result.append(part)
        }
        return result
    }
}

public struct Features: Decodable, Sendable {
    public var location = false
    public var locationName = false
    public var locationCoordinates = false
    public var drafts = false
    /// Whether posts can have tags, including from hashtags.
    public var tags = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case location, locationName = "location_name", locationCoordinates = "location_coordinates", drafts, tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        location = try c.decodeIfPresent(Bool.self, forKey: .location) ?? false
        locationName = try c.decodeIfPresent(Bool.self, forKey: .locationName) ?? false
        locationCoordinates = try c.decodeIfPresent(Bool.self, forKey: .locationCoordinates) ?? false
        drafts = try c.decodeIfPresent(Bool.self, forKey: .drafts) ?? false
        tags = try c.decodeIfPresent(Bool.self, forKey: .tags) ?? false
    }
}

public struct TokenResponse: Decodable, Sendable {
    public var token: String
    public var tokenType: String
    public var user: User
    enum CodingKeys: String, CodingKey { case token, tokenType = "token_type", user }
}

/// The answer to a login request: a token, or a login waiting for the user.
public enum LoginResult: Decodable, Sendable {
    case loggedIn(TokenResponse)
    case step(LoginStep)

    enum CodingKeys: String, CodingKey { case step }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let step = try c.decodeIfPresent(LoginStep.self, forKey: .step) {
            self = .step(step)
        } else {
            self = .loggedIn(try TokenResponse(from: decoder))
        }
    }
}

/// The next form of a login with more than one step, such as for an emailed
/// code. The app sends its fields with `requestId`. See "Login steps" in
/// API.md.
public struct LoginStep: Decodable, Sendable, Equatable {
    /// A secret: anyone with it can continue the login. Kept only in memory.
    public var requestId: String
    /// The step's heading, or nil for the usual one.
    public var title: String?
    public var description: String?
    public var submitLabel: String
    public var fields: [AuthField]

    enum CodingKeys: String, CodingKey { case requestId = "request_id", title, description, submitLabel = "submit_label", fields }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestId = try c.decode(String.self, forKey: .requestId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        submitLabel = try c.decodeIfPresent(String.self, forKey: .submitLabel) ?? "Continue"
        fields = try c.decodeIfPresent([AuthField].self, forKey: .fields) ?? []
    }
}

public struct User: Decodable, Sendable {
    public var id: Int64
    public var name: String
    public var url: String
    public var permissions: Permissions

    enum CodingKeys: String, CodingKey { case id, name, url, permissions }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        url = try c.decode(String.self, forKey: .url)
        permissions = try c.decodeIfPresent(Permissions.self, forKey: .permissions) ?? Permissions()
    }
}

public struct Permissions: Decodable, Sendable {
    public var create = false
    public var publish = false
    public init() {}
    enum CodingKeys: String, CodingKey { case create, publish }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        create = try c.decodeIfPresent(Bool.self, forKey: .create) ?? false
        publish = try c.decodeIfPresent(Bool.self, forKey: .publish) ?? false
    }
}

public struct Media: Decodable, Sendable, Identifiable, Hashable {
    public var id: Int64
    public var type: String?
    public var status: String
    public var filename: String
    public var mimeType: String
    public var size: Int64
    public var width: Int?
    public var height: Int?
    public var duration: Double?
    public var url: String
    /// A smaller image for lists and previews, made by the site's image style.
    public var thumbnail: Thumbnail?
    public var alt: String

    enum CodingKeys: String, CodingKey {
        case id, type, status, filename, mimeType = "mime_type", size, width, height, duration, url, thumbnail, alt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        type = try c.decodeIfPresent(String.self, forKey: .type)
        status = try c.decode(String.self, forKey: .status)
        filename = try c.decode(String.self, forKey: .filename)
        mimeType = try c.decode(String.self, forKey: .mimeType)
        size = try c.decode(Int64.self, forKey: .size)
        width = try c.decodeIfPresent(Int.self, forKey: .width)
        height = try c.decodeIfPresent(Int.self, forKey: .height)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration)
        url = try c.decode(String.self, forKey: .url)
        thumbnail = try c.decodeIfPresent(Thumbnail.self, forKey: .thumbnail)
        alt = try c.decodeIfPresent(String.self, forKey: .alt) ?? ""
    }

    public var isVideo: Bool { type == "video" }

    /// Width over height, from the original's size, or else its thumbnail's,
    /// or nil if neither is known.
    public var aspectRatio: Double? {
        if let width, let height, width > 0, height > 0 { return Double(width) / Double(height) }
        if let w = thumbnail?.width, let h = thumbnail?.height, w > 0, h > 0 { return Double(w) / Double(h) }
        return nil
    }
}

extension Array where Element == Media {
    /// The tallest a feed carousel can be, as width over height: 4:5.
    public static let tallestCarousel = 4.0 / 5.0
    /// The widest a feed carousel can be: 1.91:1.
    public static let widestCarousel = 1.91

    /// The shape of a post's media carousel in the feed, as width over height.
    ///
    /// The first item sets it, between 4:5 and 1.91:1, as in social media
    /// feeds. Every item is cropped to it, so the post doesn't change height
    /// as the user swipes. Without a known size it's square.
    public var carouselAspectRatio: Double {
        guard let ratio = first?.aspectRatio else { return 1 }
        return Swift.min(Swift.max(ratio, Self.tallestCarousel), Self.widestCarousel)
    }
}

public struct Thumbnail: Decodable, Sendable, Hashable {
    public var url: String
    public var width: Int?
    public var height: Int?
}

public struct Location: Codable, Sendable, Equatable {
    public var name: String?
    public var latitude: Double?
    public var longitude: Double?
    public init(name: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct Post: Decodable, Sendable, Identifiable {
    public var id: Int64
    public var url: String
    public var apiUrl: String
    public var status: String
    public var description: String
    public var date: String
    public var location: Location?
    public var media: [Media]
    /// The post's tags, including those from hashtags in the description.
    public var tags: [String]
    public var created: String
    public var changed: String
    public var permissions: PostPermissions

    enum CodingKeys: String, CodingKey {
        case id, url, apiUrl = "api_url", status, description, date, location, media, tags, created, changed, permissions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        url = try c.decode(String.self, forKey: .url)
        apiUrl = try c.decode(String.self, forKey: .apiUrl)
        status = try c.decode(String.self, forKey: .status)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        date = try c.decode(String.self, forKey: .date)
        location = try c.decodeIfPresent(Location.self, forKey: .location)
        media = try c.decodeIfPresent([Media].self, forKey: .media) ?? []
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        created = try c.decode(String.self, forKey: .created)
        changed = try c.decode(String.self, forKey: .changed)
        permissions = try c.decodeIfPresent(PostPermissions.self, forKey: .permissions) ?? PostPermissions()
    }

    public var isDraft: Bool { status == "draft" }
}

/// What the current user may do with a post.
public struct PostPermissions: Decodable, Sendable {
    public var edit = false
    public var delete = false
    public init() {}
    enum CodingKeys: String, CodingKey { case edit, delete }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        edit = try c.decodeIfPresent(Bool.self, forKey: .edit) ?? false
        delete = try c.decodeIfPresent(Bool.self, forKey: .delete) ?? false
    }
}

public struct TagSuggestions: Decodable, Sendable {
    public var tags: [String]
}

public struct PostList: Decodable, Sendable {
    public var posts: [Post]
    public var page: Int
    public var limit: Int
    public var total: Int
}

struct ErrorBody: Decodable {
    struct Detail: Decodable {
        var code: String
        var message: String
        var field: String?
        var restart: Bool?
    }
    var error: Detail
}

/// An error response from the API.
/// Discovery for a site being added.
public struct SiteDiscovery: Sendable {
    /// The site's address after any redirects, such as "https://www.example.com"
    /// for "example.com". Requests use this address.
    public var siteURL: String
    public var discovery: Discovery
}

public struct APIError: Error, LocalizedError, Sendable {
    public var status: Int
    public var code: String
    public var message: String
    public var field: String?
    /// During a login, whether it must start again from the first form.
    public var restart = false
    public var errorDescription: String? { message }
    public var isUnauthorized: Bool { status == 401 }
}
