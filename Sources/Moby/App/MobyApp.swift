import SwiftUI

/// The screens, as pushed onto the navigation stack. See specifications.md
/// section 4.
enum Route: Hashable {
    case login(siteId: String?)
    case feed
    case post(Int64)
    case editor(postId: Int64?)
    case settings(siteId: String)
}

/// Tells screens below the top one what changed, as Android's saved state
/// handles do.
@MainActor
@Observable
final class Router {
    var path: [Route] = []
    /// Incremented when a new post is saved, so the feed reloads.
    var postSaved = 0
    /// The last edited post, so the feed and post page reload it.
    var postEdited: (id: Int64, version: Int)?
    /// The last deleted post, so the feed removes it.
    var postDeleted: Int64?

    func backToSites() { path.removeAll() }

    /// Opens a logged-in site's feed, replacing everything above Sites.
    func openFeed() { path = [.feed] }
}

@main
struct MobyApp: App {
    @State private var model = AppModel()
    @State private var router = Router()

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $router.path) {
                SitesView()
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .login(let siteId): LoginView(siteId: siteId)
                        case .feed: FeedView()
                        case .post(let id): PostView(postId: id)
                        case .editor(let postId): EditorView(postId: postId)
                        case .settings(let siteId): SettingsView(siteId: siteId)
                        }
                    }
            }
            .environment(model)
            .environment(router)
            .tint(.mobyAction)
        }
    }
}
