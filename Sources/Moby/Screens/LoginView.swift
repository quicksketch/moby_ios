import MobyCore
import SwiftUI
import UIKit

/// Adds a site, or logs in to a saved one. See SPECIFICATIONS.md, "Add site
/// and log in".
struct LoginView: View {
    let siteId: String?
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var address = ""
    @State private var discovery: Discovery?
    @State private var setupIssues: [SetupIssue] = []
    @State private var credentials: [String: String] = [:]
    @State private var loading = false
    @State private var error: String?
    @State private var errorField: String?
    @FocusState private var focused: String?

    private var savedSite: SavedSite? { model.site(siteId) }

    static let siteAddressDescription =
        "URL of a site that has the Moby module or plugin installed (Backdrop, Drupal, or WordPress)."

    var body: some View {
        Form {
            if let discovery, let auth = discovery.auth {
                Section {
                    Text("Log in to \(discovery.site.name)").font(.headline)
                    if !setupIssues.isEmpty { SetupIssuesView(title: "Some features aren't available on this site", issues: setupIssues) }
                    // The form is built from the site's authentication
                    // mechanism, so other mechanisms work without app changes.
                    ForEach(auth.fields, id: \.name) { field in
                        credentialField(field, isLast: field == auth.fields.last)
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                // Its own section, so the fields' box closes above it.
                Section {
                    Button { logIn() } label: { ButtonLabel(text: "Log in", loading: loading).frame(maxWidth: .infinity) }
                        .disabled(loading)
                        .prominentFormRow()
                }
                Section {
                    if let reset = auth.passwordResetUrl, let url = URL(string: reset) {
                        Button("Forgot your password?") { openURL(url) }
                    }
                    if savedSite == nil {
                        Button("Use a different site") { changeSite() }.disabled(loading)
                    }
                }
            } else if savedSite != nil && error == nil && setupIssues.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting to \(address)…")
                }
            } else {
                Section {
                    // A label above the field, like Place name's.
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Site address")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        TextField("Site address", text: $address, prompt: Text("example.com"))
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.go).onSubmit(connect)
                            .accessibilityHint(Self.siteAddressDescription)
                            .focused($focused, equals: "siteUrl")
                            .accessibilityIdentifier("siteUrl")
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                    if !setupIssues.isEmpty { SetupIssuesView(title: "This site isn't ready for posting from the app", issues: setupIssues) }
                } footer: {
                    Text(Self.siteAddressDescription)
                }
                Section {
                    // As wide as its label, and centered.
                    Button { connect() } label: { ButtonLabel(text: "Continue", loading: loading) }
                        .disabled(loading)
                        .prominentFormRow()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle(savedSite == nil ? "Add site" : "Log in")
        .onAppear {
            if let savedSite, discovery == nil {
                address = savedSite.url
                connect()
            } else if savedSite == nil && discovery == nil {
                // Adding a site starts with its address.
                focused = "siteUrl"
            }
        }
    }

    @ViewBuilder private func credentialField(_ field: AuthField, isLast: Bool) -> some View {
        let binding = Binding(get: { credentials[field.name] ?? "" }, set: { credentials[field.name] = $0 })
        Group {
            if field.type == "password" {
                SecureField(field.label, text: binding).textContentType(.password)
            } else {
                TextField(field.label, text: binding)
                    .keyboardType(field.type == "email" ? .emailAddress : .default)
                    .textContentType(field.type == "email" ? .emailAddress : .username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .focused($focused, equals: field.name)
        .submitLabel(isLast ? .done : .next)
        .onSubmit {
            if isLast { logIn() } else if let fields = discovery?.auth?.fields, let i = fields.firstIndex(of: field) { focused = fields[i + 1].name }
        }
        .overlay(alignment: .trailing) {
            if errorField == field.name { Image(systemName: "exclamationmark.circle").foregroundStyle(.red) }
        }
        .accessibilityIdentifier("credential_\(field.name)")
    }

    /// Checks that the site runs Moby, and how to log in.
    private func connect() {
        guard let url = SiteAddress.normalize(address) else {
            error = "Enter the site's address."
            return
        }
        address = url
        setupIssues = []
        run {
            let result = try await model.api(url: url).discover()
            setupIssues = result.setupIssues
            // A site whose module is too old for the app, or an app too old
            // for the site, can't be used.
            if let message = result.compatibility.blockingMessage {
                error = message
                return
            }
            if result.isUsable {
                discovery = result
            } else if result.setupIssues.isEmpty {
                // Sites with older versions of the module don't list issues.
                error = result.auth == nil ? "This site does not allow logging in from the app." : "This site has not finished setting up posting from the app."
            }
        }
    }

    private func changeSite() {
        discovery = nil
        setupIssues = []
        credentials = [:]
        error = nil
        errorField = nil
    }

    private func logIn() {
        guard let discovery, let auth = discovery.auth else { return }
        if let missing = auth.fields.first(where: { $0.required && (credentials[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }) {
            error = "Enter your \(missing.label.lowercased())."
            errorField = missing.name
            return
        }
        run {
            let values = Dictionary(uniqueKeysWithValues: auth.fields.map { ($0.name, credentials[$0.name] ?? "") })
            let response = try await model.api(url: address).login(credentials: values, deviceName: deviceName())
            let id = model.saveLogin(url: address, info: discovery.site, token: response.token, userName: response.user.name,
                                         apiVersion: discovery.api?.version ?? 1)
            model.openSite(id)
            model.discovery = discovery
            model.user = response.user
            router.openFeed()
        }
    }

    private func run(_ block: @escaping () async throws -> Void) {
        error = nil
        errorField = nil
        loading = true
        Task {
            do {
                try await block()
            } catch {
                self.error = userMessage(for: error)
                errorField = (error as? APIError)?.field
            }
            loading = false
        }
    }

    /// The device's model, such as "iPhone 16 Pro".
    private func deviceName() -> String {
        var info = utsname()
        uname(&info)
        let identifier = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        // Without a lookup table, the hardware identifier is the most specific name.
        return identifier.isEmpty ? UIDevice.current.model : "\(UIDevice.current.model) (\(identifier))"
    }
}

/// Lists setup issues, for the user to pass on to an administrator.
struct SetupIssuesView: View {
    let title: String
    let issues: [SetupIssue]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.subheadline.bold())
            ForEach(issues, id: \.self) { issue in
                Label {
                    Text(issue.message)
                } icon: {
                    Image(systemName: issue.isError ? "exclamationmark.triangle" : "info.circle")
                        .accessibilityLabel(issue.isError ? "Problem" : "Note")
                }
            }
        }
        .padding()
        .background(issues.contains { $0.isError } ? Color.red.opacity(0.12) : Color.mobyAction.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("setupIssues")
    }
}

struct ButtonLabel: View {
    let text: String
    let loading: Bool
    var body: some View {
        if loading { ProgressView() } else { Text(text) }
    }
}
