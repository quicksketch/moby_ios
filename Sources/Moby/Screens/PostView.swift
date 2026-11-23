import MobyCore
import SwiftUI
import WebKit

/// Shows a post's real page, as the site renders it for the user. See
/// SPECIFICATIONS.md, "Post page".
struct PostView: View {
    let postId: Int64
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var post: Post?
    @State private var loadError: String?
    @State private var pageLoading = true
    @State private var pageFailed = false
    @State private var version = 0
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var error: String?

    var body: some View {
        ZStack {
            if let post, let site = model.currentSite, let siteURL = URL(string: site.url) {
                PostPage(url: post.url, version: version, siteURL: siteURL, token: model.token(for: site)) { loading, failed in
                    pageLoading = loading
                    pageFailed = failed
                }
            }
            if let message = loadError ?? (pageFailed ? "The page couldn't be loaded." : nil) {
                VStack(spacing: 12) {
                    Text("This post couldn't be shown.").font(.headline)
                    Text(message).foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                }
                .padding()
                .background(Color(.systemBackground))
            } else if post == nil || pageLoading {
                ProgressView()
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let post, post.permissions.edit || post.permissions.delete {
                FloatingActions {
                    if post.permissions.edit {
                        Button { router.path.append(.editor(postId: postId)) } label: {
                            Label("Edit", systemImage: "pencil").labelStyle(.titleAndIcon).padding(.horizontal, 8).touchTarget(width: 72, height: 48)
                        }
                        .accessibilityLabel("Edit post")
                    }
                    if post.permissions.edit && post.permissions.delete {
                        // Keeps the two well apart.
                        Divider().frame(height: 28)
                    }
                    if post.permissions.delete {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("Delete", systemImage: "trash").labelStyle(.titleAndIcon).padding(.horizontal, 8).touchTarget(width: 72, height: 48)
                        }
                        .foregroundStyle(Color(UIColor.systemRed))
                        .accessibilityLabel("Delete post")
                        .disabled(deleting)
                    }
                }
                .tint(.mobyAction)
            }
        }
        .overlay(alignment: .bottom) { if let error { Toast(text: error) { self.error = nil } } }
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete this post?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This can't be undone.") }
        .task { await load() }
        .onChange(of: router.postEdited?.version) { if router.postEdited?.id == postId { Task { await load() } } }
    }

    private func load() async {
        loadError = nil
        do {
            post = try await model.api().getPost(postId)
            version += 1
        } catch let e as APIError where e.isUnauthorized {
            logOut()
        } catch {
            loadError = userMessage(for: error)
        }
    }

    private func delete() async {
        error = nil
        deleting = true
        defer { deleting = false }
        do {
            do {
                try await model.api().deletePost(postId)
            } catch let e as APIError where e.status == 404 {
                // It's already gone, such as when retrying after a timeout.
            }
            router.postDeleted = postId
            router.path.removeLast()
        } catch let e as APIError where e.isUnauthorized {
            logOut()
        } catch {
            self.error = userMessage(for: error)
        }
    }

    private func logOut() {
        if let id = model.currentId { model.forgetToken(id) }
        router.backToSites()
    }
}

/// A web view of the post's page. The token is sent only to the site itself,
/// and links open in the browser.
struct PostPage: UIViewRepresentable {
    let url: String
    let version: Int
    let siteURL: URL
    let token: String?
    let onLoading: (Bool, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        // Show the app's background until the page draws, rather than a flash.
        view.isOpaque = false
        view.backgroundColor = .clear
        view.navigationDelegate = context.coordinator
        // Room below the page's end for the floating buttons.
        view.scrollView.contentInset.bottom = floatingActionsClearance
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.loadedVersion != version, var components = URLComponents(string: url) else { return }
        context.coordinator.loadedVersion = version
        // The site's page cache answers before tokens are checked; a unique URL
        // gets the page rendered for this user.
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "moby_view", value: String(Int(Date().timeIntervalSince1970 * 1000)))]
        guard let page = components.url else { return }
        view.load(context.coordinator.request(page))
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: PostPage
        var loadedVersion = -1
        private var failed = false

        init(_ parent: PostPage) { self.parent = parent }

        func request(_ url: URL) -> URLRequest {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            if let token = parent.token, SiteAddress.isSameSite(url, site: parent.siteURL) {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            return request
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard action.targetFrame?.isMainFrame ?? true, let url = action.request.url else { return decisionHandler(.allow) }
            if action.navigationType == .linkActivated {
                // A link to the same page stays here; others open in the browser.
                if url.absoluteString.components(separatedBy: "#").first == webView.url?.absoluteString.components(separatedBy: "#").first {
                    return decisionHandler(.allow)
                }
                UIApplication.shared.open(url)
                return decisionHandler(.cancel)
            }
            // Redirects lose the request's headers, so send them again on the site.
            if action.request.value(forHTTPHeaderField: "Authorization") == nil, parent.token != nil,
               SiteAddress.isSameSite(url, site: parent.siteURL), action.navigationType == .other, webView.url != nil {
                decisionHandler(.cancel)
                webView.load(request(url))
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            failed = false
            parent.onLoading(true, false)
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 { failed = true }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.onLoading(false, failed) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { parent.onLoading(false, true) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { parent.onLoading(false, true) }
    }
}
