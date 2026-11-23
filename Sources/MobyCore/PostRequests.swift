import Foundation

/// A media item in a post being saved, by its uploaded media ID.
public struct PostMediaItem: Equatable, Sendable {
    public var id: Int64
    public var alt: String
    public init(id: Int64, alt: String) {
        self.id = id
        self.alt = alt
    }
}

/// The values of a post being created or edited.
public struct PostDraft: Sendable {
    /// The description, already encoded for the site's text format.
    public var description: String
    /// An ISO 8601 date and time with a UTC offset.
    public var date: String
    public var location: Location?
    public var media: [PostMediaItem]
    /// True for published, false for draft, nil to let the site decide.
    public var published: Bool?
    /// The tags added in the app, without those from the description's
    /// hashtags, which the site adds itself. Nil if the site has no tags.
    public var tags: [String]?

    public init(description: String, date: String, location: Location?, media: [PostMediaItem], published: Bool?, tags: [String]? = nil) {
        self.description = description
        self.date = date
        self.location = location
        self.media = media
        self.published = published
        self.tags = tags
    }
}

/// Builds the JSON bodies for creating and updating posts. See
/// specifications.md, "Post editor", for the rules.
public enum PostRequests {

    /// The body of POST /posts. `clientId` stays the same when the request is
    /// retried, so a post is never created twice.
    public static func create(clientId: String, draft: PostDraft) -> [String: Any] {
        var body = fields(draft, isUpdate: false)
        body["client_id"] = clientId
        return body
    }

    /// The body of PATCH /posts/{id}. The media list replaces the post's
    /// media, and a missing location clears it.
    public static func update(_ draft: PostDraft) -> [String: Any] {
        fields(draft, isUpdate: true)
    }

    private static func fields(_ draft: PostDraft, isUpdate: Bool) -> [String: Any] {
        var body: [String: Any] = [:]
        // An empty description is only sent when updating, to clear it.
        if !draft.description.isEmpty || isUpdate {
            body["description"] = draft.description
        }
        body["date"] = draft.date
        if let location = draft.location, location.name != nil || location.latitude != nil {
            var value: [String: Any] = [:]
            if let name = location.name { value["name"] = name }
            if let lat = location.latitude, let lng = location.longitude {
                value["latitude"] = lat
                value["longitude"] = lng
            }
            body["location"] = value
        } else if isUpdate {
            body["location"] = NSNull()
        }
        body["media"] = draft.media.map { ["id": $0.id, "alt": $0.alt] as [String: Any] }
        if let published = draft.published {
            body["status"] = published ? "published" : "draft"
        }
        if let tags = draft.tags {
            body["tags"] = tags
        }
        return body
    }
}
