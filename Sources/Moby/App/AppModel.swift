import Foundation
import MobyCore
import Observation

/// A site the user has added. Its token is kept in the Keychain; `loggedIn`
/// records whether there is one. See SPECIFICATIONS.md section 3.
struct SavedSite: Codable, Identifiable, Hashable {
    var id: String
    var url: String
    var name: String?
    var userName: String?
    var loggedIn: Bool
    var favicon: String?
    /// A title the user chose, shown instead of the site's name.
    var customTitle: String?
    /// The site's API version when last checked, or nil if not known yet.
    var apiVersion: Int?

    /// Whether the site's module lacks changes the app uses that users would
    /// notice.
    var needsUpdate: Bool {
        guard let apiVersion, case .behind(_, let missing) = Compatibility.of(ApiInfo(version: apiVersion, minVersion: 1)) else { return false }
        return !missing.isEmpty
    }

    var displayName: String { customTitle ?? name ?? URL(string: url)?.host ?? url }
}

/// A site's settings in the app, kept when logging out and deleted with the
/// site.
struct SiteSettings: Codable {
    var includeLocation = true
    var publishByDefault = true
    /// The update notice the user dismissed, as "{site version}:{app
    /// version}", so it comes back when the gap between them changes.
    var dismissedUpdateNotice: String?
}

/// The app's shared state: the saved sites, and the open site's discovery
/// document and user.
@MainActor
@Observable
final class AppModel {
    private let defaults = UserDefaults.standard
    private(set) var sites: [SavedSite] = []
    var currentId: String? {
        didSet { defaults.set(currentId, forKey: "current") }
    }
    /// The open site's discovery document and user, once loaded.
    var discovery: Discovery?
    var user: User?

    init() {
        if let data = defaults.data(forKey: "sites"), let saved = try? JSONDecoder().decode([SavedSite].self, from: data) {
            sites = saved
        }
        currentId = defaults.string(forKey: "current")
    }

    var currentSite: SavedSite? { sites.first { $0.id == currentId } }

    func site(_ id: String?) -> SavedSite? { sites.first { $0.id == id } }

    // MARK: - API

    func api(for site: SavedSite) -> MobyAPI {
        let id = site.id
        return MobyAPI(siteURL: site.url, transport: URLSessionTransport.shared) { Keychain.get(id) }
    }

    /// An API client for the open site.
    func api() -> MobyAPI {
        guard let site = currentSite else { fatalError("No site is open.") }
        return api(for: site)
    }

    func api(url: String) -> MobyAPI { MobyAPI(siteURL: url, transport: URLSessionTransport.shared) }

    func token(for site: SavedSite?) -> String? { site.flatMap { Keychain.get($0.id) } }

    func openSite(_ id: String) {
        if currentId != id {
            discovery = nil
            user = nil
            currentId = id
        }
    }

    func requireDiscovery() async throws -> Discovery {
        if let discovery { return discovery }
        let result = try await api().discover()
        discovery = result
        if let id = currentId { updateInfo(id, result) }
        return result
    }

    func requireUser() async throws -> User {
        if let user { return user }
        let result = try await api().me()
        user = result
        return result
    }

    // MARK: - Sites

    /// Saves a login, adding the site or updating the one with the same URL.
    @discardableResult
    func saveLogin(url: String, info: SiteInfo, token: String, userName: String, apiVersion: Int? = nil) -> String {
        let existing = sites.first { $0.url.lowercased() == url.lowercased() }
        let site = SavedSite(id: existing?.id ?? UUID().uuidString, url: url, name: info.name, userName: userName,
                             loggedIn: true, favicon: info.favicon, customTitle: existing?.customTitle, apiVersion: apiVersion)
        Keychain.set(token, for: site.id)
        save(existing == nil ? sites + [site] : sites.map { $0.id == site.id ? site : $0 })
        return site.id
    }

    func updateInfo(_ id: String, _ discovery: Discovery) {
        save(sites.map { site in
            guard site.id == id else { return site }
            return with(site) {
                $0.name = discovery.site.name
                $0.favicon = discovery.site.favicon
                $0.apiVersion = discovery.api?.version ?? 1
            }
        })
    }

    /// Sets the user's own title. Blank, or the site's own name, removes it.
    func setCustomTitle(_ id: String, _ title: String?) {
        save(sites.map { site in
            guard site.id == id else { return site }
            let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return with(site) { $0.customTitle = (trimmed?.isEmpty ?? true) || trimmed == site.name ? nil : trimmed }
        })
    }

    /// Forgets a site's token locally, keeping the site.
    func forgetToken(_ id: String) {
        Keychain.delete(id)
        save(sites.map { $0.id == id ? with($0) { $0.loggedIn = false } : $0 })
        if id == currentId {
            discovery = nil
            user = nil
        }
    }

    /// Logs out, revoking the token on the site. It is logged out locally even
    /// if that fails.
    func logOut(_ site: SavedSite) async {
        _ = try? await api(for: site).logout()
        forgetToken(site.id)
    }

    func remove(_ site: SavedSite) async {
        if site.loggedIn { await logOut(site) }
        save(sites.filter { $0.id != site.id })
        defaults.removeObject(forKey: "settings_\(site.id)")
        if currentId == site.id { currentId = nil }
    }

    // MARK: - Settings

    func settings(_ id: String) -> SiteSettings {
        defaults.data(forKey: "settings_\(id)").flatMap { try? JSONDecoder().decode(SiteSettings.self, from: $0) } ?? SiteSettings()
    }

    func setSettings(_ settings: SiteSettings, for id: String) {
        defaults.set(try? JSONEncoder().encode(settings), forKey: "settings_\(id)")
    }

    private func save(_ list: [SavedSite]) {
        sites = list
        defaults.set(try? JSONEncoder().encode(list), forKey: "sites")
    }
}

func with<T>(_ value: T, _ change: (inout T) -> Void) -> T {
    var copy = value
    change(&copy)
    return copy
}
