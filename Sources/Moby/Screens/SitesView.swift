import MobyCore
import SwiftUI

/// The list of sites and whether the user is logged in to each. See
/// SPECIFICATIONS.md, "Sites".
struct SitesView: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var confirmLogOut: SavedSite?
    @State private var confirmRemove: SavedSite?
    @State private var busy = false

    var body: some View {
        Group {
            if model.sites.isEmpty {
                VStack(spacing: 16) {
                    Text("No sites connected yet.").font(.headline)
                    Button { router.path.append(.login(siteId: nil)) } label: { Label("Add site", systemImage: "plus") }
                        .buttonStyle(.mobyProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) { PrivacyPolicyLink().padding(.bottom, 8) }
            } else {
                List {
                    Section {
                        ForEach(model.sites) { site in
                            Button { open(site) } label: { SiteRow(site: site) }
                                // Plain, so the row's text isn't tinted like a link.
                                .buttonStyle(.plain)
                                .disabled(busy)
                                .contextMenu { menu(site) }
                                .swipeActions { Button("Remove site", role: .destructive) { confirmRemove = site } }
                                .overlay(alignment: .trailing) {
                                    Menu { menu(site) } label: { Image(systemName: "ellipsis.circle").font(.title3).touchTarget() }
                                        .accessibilityLabel("Options for \(site.displayName)")
                                        .disabled(busy)
                                }
                        }
                    } footer: {
                        PrivacyPolicyLink().frame(maxWidth: .infinity).padding(.top, 8)
                    }
                }
                // Room to scroll the link clear of the Add site button.
                .contentMargins(.bottom, floatingActionsClearance, for: .scrollContent)
                .overlay(alignment: .bottomTrailing) {
                    FloatingPillButton(title: "Add site", systemImage: "plus") { router.path.append(.login(siteId: nil)) }
                }
            }
        }
        .navigationTitle("Sites")
        // A small, centered title, like the other screens'.
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshInfo() }
        .alert("Log out of \(confirmLogOut?.displayName ?? "")?", isPresented: present($confirmLogOut)) {
            Button("Log out") { run { await model.logOut(confirmLogOut!) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove \(confirmRemove?.displayName ?? "")?", isPresented: present($confirmRemove)) {
            Button("Remove", role: .destructive) { run { await model.remove(confirmRemove!) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmRemove?.loggedIn == true
                 ? "You'll be logged out, and the app's settings for this site will be deleted. Your posts stay on the site."
                 : "The app's settings for this site will be deleted. Your posts stay on the site.")
        }
    }

    @ViewBuilder private func menu(_ site: SavedSite) -> some View {
        Button("Settings") { model.openSite(site.id); router.path.append(.settings(siteId: site.id)) }
        if site.loggedIn { Button("Log out") { confirmLogOut = site } }
        Button("Remove site", role: .destructive) { confirmRemove = site }
    }

    private func open(_ site: SavedSite) {
        if site.loggedIn {
            model.openSite(site.id)
            router.openFeed()
        } else {
            router.path.append(.login(siteId: site.id))
        }
    }

    private func run(_ action: @escaping () async -> Void) {
        busy = true
        Task {
            await action()
            busy = false
        }
    }

    /// Keeps each site's name and favicon up to date. Sites that can't be
    /// reached keep what was saved.
    private func refreshInfo() async {
        await withTaskGroup(of: Void.self) { group in
            for site in model.sites {
                let api = model.api(for: site)
                group.addTask {
                    if let info = try? await api.discover() { await model.updateInfo(site.id, info) }
                }
            }
        }
    }
}

/// Opens Moby's privacy policy in the browser. The App Store and Google Play
/// require a link to it in the app. It needs no login.
struct PrivacyPolicyLink: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(URL(string: "https://mobyapp.org/privacy/")!) } label: {
            Text("Privacy policy").touchTarget()
        }
        .buttonStyle(.plain)
        .font(.body)
        .foregroundStyle(Color.mobyAction)
        .textCase(nil)
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("privacyPolicy")
    }
}

struct SiteRow: View {
    let site: SavedSite

    var body: some View {
        HStack(spacing: 16) {
            SiteIcon(site: site)
            VStack(alignment: .leading, spacing: 2) {
                Text(site.displayName).font(.headline).lineLimit(1)
                Text(site.url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                SessionIndicator(site: site)
                if site.needsUpdate {
                    Text("Site update available").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 44)
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
    }
}

/// The site's favicon, or the first letter of its name until it loads.
struct SiteIcon: View {
    let site: SavedSite

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color.mobyAction.opacity(0.15))
            Text(site.displayName.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?")
                .font(.headline)
            if let favicon = site.favicon, let url = URL(string: favicon) {
                // AsyncImage can't show SVG favicons, which keep the letter.
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit().padding(4).background(Color(.systemBackground))
                } placeholder: { EmptyView() }
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}

/// A green dot when logged in, gray when logged out, read with its label.
struct SessionIndicator: View {
    let site: SavedSite

    var body: some View {
        let label = !site.loggedIn ? "Logged out" : site.userName.map { "Logged in as \($0)" } ?? "Logged in"
        HStack(spacing: 6) {
            Circle().fill(site.loggedIn ? Color(red: 0x2E / 255, green: 0x9E / 255, blue: 0x4F / 255) : Color.gray)
                .frame(width: 10, height: 10)
            Text(label).font(.caption).foregroundStyle(site.loggedIn ? .primary : .secondary)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A binding that is true while an optional value is set.
func present<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
}
