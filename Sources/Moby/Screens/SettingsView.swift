import SwiftUI

/// A site's settings in the app. See specifications.md, "Settings".
struct SettingsView: View {
    let siteId: String
    @Environment(AppModel.self) private var model
    @State private var title = ""
    @State private var settings = SiteSettings()

    var body: some View {
        let site = model.site(siteId)
        Form {
            Section {
                Text("These settings apply to \(site?.displayName ?? "this site"). Each site has its own.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    TextField("Site title", text: $title, prompt: Text(site?.name ?? ""))
                        .onChange(of: title) { model.setCustomTitle(siteId, title) }
                        .accessibilityIdentifier("siteTitle")
                    if site?.customTitle != nil, let name = site?.name {
                        Button {
                            title = name
                            model.setCustomTitle(siteId, nil)
                        } label: { Image(systemName: "arrow.counterclockwise") }
                            .accessibilityLabel("Use the site's title")
                    }
                }
                Text(site?.customTitle != nil
                     ? "Your own title, shown in the app instead of the site's."
                     : "The site's own title. Change it to show something else in the app.")
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                SectionHeading("Site")
            }
            Section {
                Toggle(isOn: $settings.includeLocation) {
                    VStack(alignment: .leading) {
                        Text("Include Location")
                        Text("Fill in your current location on new posts.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $settings.publishByDefault) {
                    VStack(alignment: .leading) {
                        Text("Publish by Default")
                        Text("Start new posts as published. When off, they start as drafts.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                SectionHeading("Defaults")
            }
        }
        .tint(.mobyAccent)
        .navigationTitle("Settings")
        .onAppear {
            title = site?.customTitle ?? site?.name ?? ""
            settings = model.settings(siteId)
        }
        .onChange(of: settings.includeLocation) { model.setSettings(settings, for: siteId) }
        .onChange(of: settings.publishByDefault) { model.setSettings(settings, for: siteId) }
    }
}
