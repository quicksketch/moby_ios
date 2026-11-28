import Foundation

/// The API version this app is built for, and what it does on sites with an
/// older one. See "Versioning" in moby_docs/API.md and SPECIFICATIONS.md.
///
/// Every API change bumps the version. When the app starts using a change,
/// raise `current` to its version and add it to `changes`, with a label if
/// users would notice it, and make the code that uses it check
/// `Discovery.supports(_:)` first.
public enum ApiVersion {
    /// The version the app is built for, sent as ?api= on every request.
    public static let current = 2

    /// The oldest site version the app can work with at all.
    public static let minSite = 2

    /// A change to the API after `minSite`.
    public struct Change: Sendable {
        public var version: Int
        /// What users gain from it, such as "Tags", or nil if they wouldn't
        /// notice it.
        public var label: String?
        /// What the app does on sites without it, for developers.
        public var fallback: String
        public init(version: Int, label: String?, fallback: String) {
            self.version = version
            self.label = label
            self.fallback = fallback
        }
    }

    /// The changes the app uses, oldest first. `minSite` is the baseline.
    public static let changes: [Change] = []
}

/// Whether the app can use a site, from its discovery document.
public enum Compatibility: Equatable, Sendable {
    /// The site has every change the app uses.
    case current
    /// The site's module is older than the app. The app works, without the
    /// changes the site lacks; `missing` lists the ones users would notice.
    case behind(siteVersion: Int, missing: [String])
    /// The site's module is too old for the app to use at all.
    case siteTooOld
    /// The app is older than the oldest version the site serves.
    case appTooOld

    public var isUnsupported: Bool { self == .siteTooOld || self == .appTooOld }

    /// A message for the user when the site can't be used, or nil.
    public var blockingMessage: String? {
        switch self {
        case .siteTooOld: "This site's Moby module needs updating before the app can use it. Ask the site's administrator to update it."
        case .appTooOld: "Update the Moby app to post to this site."
        default: nil
        }
    }

    /// Works out the app's compatibility with a site.
    public static func of(_ api: ApiInfo?, appVersion: Int = ApiVersion.current, minSite: Int = ApiVersion.minSite,
                          changes: [ApiVersion.Change] = ApiVersion.changes) -> Compatibility {
        // A site without "api_version" predates versioning: version 1.
        let siteVersion = api?.version ?? 1
        let siteMin = api?.minVersion ?? 1
        if appVersion < siteMin { return .appTooOld }
        if siteVersion < minSite { return .siteTooOld }
        if siteVersion >= appVersion { return .current }
        let missing = changes.filter { $0.version > siteVersion && $0.version <= appVersion }.compactMap(\.label)
        return .behind(siteVersion: siteVersion, missing: missing)
    }
}

extension Discovery {
    /// Whether the site has an API change, by the version that added it.
    public func supports(_ version: Int) -> Bool { (api?.version ?? 1) >= version }

    /// The app's compatibility with this site.
    public var compatibility: Compatibility { .of(api) }
}
