import MobyCore
import SwiftUI

/// The open site's recent posts. See SPECIFICATIONS.md, "Feed".
@MainActor
@Observable
final class FeedModel {
    static let pageSize = 20
    var posts: [Post] = []
    /// How the site stores descriptions, and the formatting it keeps.
    var descriptionInfo = DescriptionInfo()
    /// The order the site shows a post's parts in, which the cards follow.
    var postOrder = DisplayInfo.defaultOrder
    /// What the site's module lacks that the app could use, for the update
    /// notice, or nil when there's nothing to show or it was dismissed.
    var updateNotice: [String]?
    private var updateNoticeKey: String?
    var refreshing = false
    var loadingMore = false
    var hasMore = false
    var error: String?
    var loggedOut = false
    private var page = 0
    /// Deleted posts, so a response already on its way can't add them back.
    private var deletedIds = Set<Int64>()
    private var reloadPage = false

    func refresh(_ model: AppModel) async {
        guard !refreshing else { return }
        refreshing = true
        await load(model, page: 0)
    }

    func loadMore(_ model: AppModel) async {
        guard !loadingMore, !refreshing, hasMore else { return }
        loadingMore = true
        await load(model, page: page + 1)
    }

    private func load(_ model: AppModel, page: Int) async {
        error = nil
        do {
            let discovery = try await model.requireDiscovery()
            descriptionInfo = discovery.description
            postOrder = discovery.display.parts
            showUpdateNotice(discovery.compatibility, model)
            let result = try await model.api().listPosts(page: page, limit: Self.pageSize)
            if page == 0 { posts = [] }
            // Skip posts already shown, in case new posts shifted the pages.
            let shown = Set(posts.map(\.id))
            posts += result.posts.filter { !shown.contains($0.id) && !deletedIds.contains($0.id) }
            self.page = page
            hasMore = (page + 1) * result.limit < result.total
        } catch let e as APIError where e.isUnauthorized {
            if let id = model.currentId { model.forgetToken(id) }
            loggedOut = true
        } catch {
            self.error = userMessage(for: error)
        }
        refreshing = false
        loadingMore = false
        if reloadPage {
            reloadPage = false
            await reloadLastPage(model)
        }
    }

    /// Shows the update notice for a site that's behind, unless dismissed.
    private func showUpdateNotice(_ compatibility: Compatibility, _ model: AppModel) {
        guard case .behind(let siteVersion, let missing) = compatibility, !missing.isEmpty, let id = model.currentId else {
            updateNotice = nil
            return
        }
        // Dismissing lasts until the site or the app changes version.
        let key = "\(siteVersion):\(ApiVersion.current)"
        updateNoticeKey = key
        updateNotice = model.settings(id).dismissedUpdateNotice == key ? nil : missing
    }

    func dismissUpdateNotice(_ model: AppModel) {
        guard let id = model.currentId else { return }
        var settings = model.settings(id)
        settings.dismissedUpdateNotice = updateNoticeKey
        model.setSettings(settings, for: id)
        updateNotice = nil
    }

    /// Shows the changes to an edited post, keeping its place in the feed.
    func reloadPost(_ model: AppModel, id: Int64) async {
        guard let post = try? await model.api().getPost(id), let index = posts.firstIndex(where: { $0.id == id }) else { return }
        posts[index] = post
    }

    /// Removes a deleted post. Later posts each move up one place on the
    /// site, so the last page loaded is loaded again, so "Load more" doesn't
    /// skip a post.
    func removeDeleted(_ model: AppModel, id: Int64) async {
        deletedIds.insert(id)
        posts.removeAll { $0.id == id }
        if loadingMore || refreshing { reloadPage = true } else { await reloadLastPage(model) }
    }

    private func reloadLastPage(_ model: AppModel) async {
        guard hasMore else { return }
        loadingMore = true
        await load(model, page: page)
    }
}

struct FeedView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var feed = FeedModel()
    @State private var confirmLogOut = false
    /// Incremented when the feed is shown afresh, after a post is saved. The
    /// list is then replaced by a new one, which starts at the top as when the
    /// feed is opened, rather than scrolling up to the new post.
    @State private var freshLoads = 0

    var body: some View {
        List {
            if let missing = feed.updateNotice {
                UpdateNotice(missing: missing) { feed.dismissUpdateNotice(model) }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(.secondarySystemBackground))
                            .padding(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    )
            }
            if feed.posts.isEmpty && !feed.refreshing {
                Text("No posts yet. Tap New post to share photos or videos.").foregroundStyle(.secondary)
            }
            ForEach(feed.posts) { post in
                Button { router.path.append(.post(post.id)) } label: {
                    PostCard(post: post, descriptionInfo: feed.descriptionInfo, order: feed.postOrder)
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.secondarySystemBackground))
                        .padding(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                )
            }
            if feed.hasMore {
                Button(feed.loadingMore ? "Loading…" : "Load more") { Task { await feed.loadMore(model) } }
                    .frame(maxWidth: .infinity)
            }
        }
        .listStyle(.plain)
        .refreshable { await feed.refresh(model) }
        .id(freshLoads)
        .onChange(of: router.postSaved) {
            Task {
                await feed.refresh(model)
                freshLoads += 1
            }
        }
        .contentMargins(.bottom, floatingActionsClearance, for: .scrollContent)
        .overlay { if feed.refreshing && feed.posts.isEmpty { ProgressView() } }
        .overlay(alignment: .bottomTrailing) {
            FloatingPillButton(title: "New post", systemImage: "plus") { router.path.append(.editor(postId: nil)) }
        }
        .overlay(alignment: .bottom) { if let error = feed.error { Toast(text: error) { feed.error = nil } } }
        // The back button on the screens after this one reads "Site", which
        // is short, while the bar shows the site's name.
        .navigationTitle("Site")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(model.currentSite?.displayName ?? "Posts").font(.headline).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { if let id = model.currentId { router.path.append(.settings(siteId: id)) } } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
                Button { confirmLogOut = true } label: { Image(systemName: "rectangle.portrait.and.arrow.right") }
                    .accessibilityLabel("Log out")
            }
        }
        .alert("Log out of \(model.currentSite?.displayName ?? "this site")?", isPresented: $confirmLogOut) {
            Button("Log out") {
                Task {
                    if let site = model.currentSite { await model.logOut(site) }
                    router.backToSites()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task { if feed.posts.isEmpty { await feed.refresh(model) } }
        .onChange(of: feed.loggedOut) { if feed.loggedOut { router.backToSites() } }
        .onChange(of: router.postEdited?.version) {
            if let id = router.postEdited?.id { Task { await feed.reloadPost(model, id: id) } }
        }
        .onChange(of: router.postDeleted) {
            if let id = router.postDeleted {
                router.postDeleted = nil
                Task { await feed.removeDeleted(model, id: id) }
            }
        }
    }
}

/// A post in the feed. Its date, photos and videos, description and location
/// are shown in `order`, the order the site shows them in. The photos and
/// videos are a carousel across the card's full width; the rest is inset.
struct PostCard: View {
    let post: Post
    let descriptionInfo: DescriptionInfo
    let order: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(order, id: \.self) { part in
                switch part {
                case "date":
                    HStack {
                        Text(IsoDates.display(post.date)).font(.subheadline.weight(.medium))
                        Spacer()
                        if post.isDraft {
                            Text("Draft").font(.caption).padding(.horizontal, 8).padding(.vertical, 4)
                                .overlay(Capsule().stroke(.secondary))
                        }
                    }
                    .padding(.horizontal, 16)
                case "location":
                    if let name = post.location?.name {
                        HStack(spacing: 3) {
                            LocationMarker()
                            Text(name).lineLimit(1)
                        }
                        .font(.caption)
                        .padding(.horizontal, 16)
                    }
                case "description":
                    let text = FormattedText.attributed(post.description, info: descriptionInfo)
                    if !text.characters.isEmpty { Text(text).lineLimit(8).padding(.horizontal, 16) }
                case "media":
                    if !post.media.isEmpty { MediaCarousel(media: post.media) }
                default:
                    EmptyView()
                }
            }
        }
        // 16 points inside the card, like the Android app's.
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }
}

/// A post's photos and videos, one at a time, swiped sideways, as in social
/// media feeds. Every item is cropped to the first one's shape, within limits,
/// so the post doesn't change height while swiping.
struct MediaCarousel: View {
    let media: [Media]
    /// The ID of the item shown.
    @State private var shown: Int64?

    private var index: Int { media.firstIndex { $0.id == shown } ?? 0 }

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(media.enumerated()), id: \.element.id) { position, item in
                        CarouselItem(media: item)
                            .containerRelativeFrame(.horizontal)
                            .accessibilityLabel(Self.label(item, position: position, count: media.count))
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $shown)
            // A single item doesn't move.
            .scrollDisabled(media.count < 2)
            .aspectRatio(media.carouselAspectRatio, contentMode: .fit)
            .overlay(alignment: .topTrailing) {
                if media.count > 1 {
                    Text("\(index + 1)/\(media.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(10)
                        .accessibilityHidden(true)
                }
            }
            if media.count > 1 {
                PageDots(count: media.count, current: index)
            }
        }
    }

    /// What VoiceOver reads for an item: its alt text, kind, and place.
    static func label(_ item: Media, position: Int, count: Int) -> String {
        let kind = item.isVideo ? "Video" : "Photo"
        let place = count > 1 ? "\(kind) \(position + 1) of \(count)" : kind
        return item.alt.isEmpty ? place : "\(item.alt), \(place)"
    }
}

/// One photo or video in a carousel, cropped to fill it.
private struct CarouselItem: View {
    let media: Media

    var body: some View {
        // The rectangle sizes the item to its slot. The image is an overlay, so
        // an image wider or taller than the carousel's shape can't make the item
        // bigger and spill into the next slot; it's cropped to the slot instead.
        Rectangle().fill(Color(.secondarySystemBackground))
            .overlay {
                // Without a thumbnail, remote videos aren't downloaded to show a frame.
                if let url = URL(string: media.thumbnail?.url ?? (media.isVideo ? "" : media.url)) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { ProgressView() }
                }
            }
            .overlay { videoBadge }
            .clipped()
            .accessibilityElement(children: .ignore)
    }

    /// The play icon and duration, over a video's thumbnail.
    private var videoBadge: some View {
        Group {
            if media.isVideo {
                let onImage = media.thumbnail != nil
                VStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.largeTitle)
                        .foregroundStyle(onImage ? .white : .primary)
                        .padding(14)
                        .background(onImage ? Color.black.opacity(0.45) : .clear, in: Circle())
                    if let duration = media.duration {
                        Text(formatDuration(duration)).font(.subheadline.monospacedDigit())
                            .foregroundStyle(onImage ? .white : .primary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(onImage ? Color.black.opacity(0.45) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
        }
    }
}

/// Dots under a carousel, the current one filled.
struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(i == current ? Color.mobyAction : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

func formatDuration(_ seconds: Double) -> String {
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}

/// A temporary message at the bottom of the screen, like Android's snackbar.
struct Toast: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        Text(text)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding()
            .task {
                UIAccessibility.post(notification: .announcement, argument: text)
                try? await Task.sleep(for: .seconds(4))
                onDismiss()
            }
            .onTapGesture(perform: onDismiss)
    }
}

/// Tells the user the site's module is older than the app, and what updating
/// it would add. Users can't update the site themselves, so it points them to
/// the administrator.
struct UpdateNotice: View {
    let missing: [String]
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This site's Moby module is out of date.").font(.subheadline.weight(.semibold))
            Text("Ask the site's administrator to update it to use: \(missing.joined(separator: ", ")).")
                .font(.subheadline)
            HStack {
                Spacer()
                Button("Dismiss", action: onDismiss).buttonStyle(.borderless).touchTarget()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .accessibilityIdentifier("updateNotice")
    }
}
