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
    /// The mechanism whose form is shown. The site's default at first.
    @State private var mechanism: AuthInfo?
    /// Whether "Log in a different way" is expanded.
    @State private var showOtherMechanisms = false
    /// A later step of the login, such as for an emailed code, or nil on the
    /// mechanism's own form.
    @State private var step: LoginStep?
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
            if let discovery, let auth = mechanism {
                Section {
                    // The form is built from the site's authentication
                    // mechanism, or the step it answered with, so other
                    // mechanisms work without app changes.
                    ForEach(fields, id: \.name) { field in
                        credentialField(field, isLast: field == fields.last)
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                } header: {
                    // Above the fields' box rather than in it, as on Android.
                    VStack(alignment: .leading, spacing: 12) {
                        Text(step?.title ?? "Log in to \(discovery.site.name)")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if step == nil && !setupIssues.isEmpty { SetupIssuesView(title: "Some features aren't available on this site", issues: setupIssues) }
                        if let description = step.map(\.description) ?? auth.description { Text(description).font(.body) }
                    }
                    .foregroundStyle(.primary)
                    .textCase(nil)
                    .padding(.bottom, 8)
                }
                // Its own section, so the fields' box closes above it.
                Section {
                    Button { logIn() } label: { ButtonLabel(text: step?.submitLabel ?? auth.submitLabel ?? "Log in", loading: loading).frame(maxWidth: .infinity) }
                        .disabled(loading)
                        .prominentFormRow()
                        .accessibilityIdentifier("logIn")
                } footer: {
                    // A link under the button, as on Android, rather than a
                    // row of its own.
                    if step == nil, let reset = auth.passwordResetUrl, let url = URL(string: reset) {
                        Button("Forgot your password?") { openURL(url) }
                            .font(.body)
                            .foregroundStyle(Color.mobyAction)
                            .textCase(nil)
                            .padding(.top, 16)
                            .accessibilityIdentifier("forgotPassword")
                    }
                }
                // Links and buttons without the rows' background, as on
                // Android, rather than a grouped list.
                Section {
                    let others = step == nil ? discovery.authMechanisms.filter { $0.mechanism != auth.mechanism } : []
                    if step != nil {
                        Button("Start over") { startOver() }
                            .foregroundStyle(Color.mobyAction)
                            .disabled(loading)
                            .accessibilityIdentifier("startOver")
                            .plainFormRow(isLink: true)
                    }
                    if !others.isEmpty {
                        Button {
                            withAnimation { showOtherMechanisms.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Text("Log in a different way")
                                Image(systemName: showOtherMechanisms ? "chevron.up" : "chevron.down")
                                    .font(.footnote.weight(.semibold))
                            }
                        }
                        .foregroundStyle(Color.mobyAction)
                        .accessibilityValue(showOtherMechanisms ? "Expanded" : "Collapsed")
                        .accessibilityIdentifier("otherMechanisms")
                        .plainFormRow(isLink: true)
                        if showOtherMechanisms {
                            ForEach(others, id: \.mechanism) { other in
                                Button { select(other) } label: { Text(other.label).frame(maxWidth: .infinity) }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .controlSize(.large)
                                    .disabled(loading)
                                    .accessibilityIdentifier("mechanism_\(other.mechanism)")
                                    .plainFormRow()
                            }
                        }
                    }
                    if step == nil && savedSite == nil {
                        Button("Use a different site") { changeSite() }
                            .foregroundStyle(Color.mobyAction)
                            .disabled(loading)
                            .plainFormRow(isLink: true)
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

    /// The fields of the form shown: the step's, or the mechanism's.
    private var fields: [AuthField] { step?.fields ?? mechanism?.fields ?? [] }

    @ViewBuilder private func credentialField(_ field: AuthField, isLast: Bool) -> some View {
        let isNumber = field.type == "number"
        let binding = Binding(get: { credentials[field.name] ?? "" }, set: { credentials[field.name] = isNumber ? $0.filter(\.isASCII).filter(\.isNumber) : $0 })
        // Only a login form's text field is a username, for password
        // AutoFill. Others, such as security questions, aren't.
        let isUsername = fields.contains { $0.type == "password" }
        // The form has no visible labels, so the label is the placeholder
        // unless the site gives one. VoiceOver always reads the label.
        let prompt = Text(field.placeholder ?? field.label)
        Group {
            if field.type == "password" {
                SecureField(field.label, text: binding, prompt: prompt).textContentType(.password)
            } else {
                TextField(field.label, text: binding, prompt: prompt)
                    .keyboardType(field.type == "email" ? .emailAddress : isNumber ? .numberPad : .default)
                    // A number field is usually a code, such as one emailed,
                    // which iOS can then offer to fill in.
                    .textContentType(field.type == "email" ? .emailAddress : isNumber ? .oneTimeCode : isUsername ? .username : nil)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .focused($focused, equals: field.name)
        .submitLabel(isLast ? .done : .next)
        .onSubmit {
            if isLast { logIn() } else if let i = fields.firstIndex(of: field) { focused = fields[i + 1].name }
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
            // Only a site being added follows a redirect, such as from
            // example.com to www.example.com, and uses the address it leads
            // to. A saved site that redirects shows an error naming its new
            // address instead, so its login can't move to another server
            // without the user knowing.
            let found = try await model.api(url: url).discoverSite(followRedirects: savedSite == nil)
            address = found.siteURL
            let result = found.discovery
            setupIssues = result.setupIssues
            // A site whose module is too old for the app, or an app too old
            // for the site, can't be used.
            if let message = result.compatibility.blockingMessage {
                error = message
                return
            }
            if result.isUsable {
                discovery = result
                mechanism = result.authMechanisms.first
            } else if result.setupIssues.isEmpty {
                // Sites with older versions of the module don't list issues.
                error = result.authMechanisms.isEmpty ? "This site does not allow logging in from the app." : "This site has not finished setting up posting from the app."
            }
        }
    }

    private func changeSite() {
        step = nil
        discovery = nil
        mechanism = nil
        showOtherMechanisms = false
        setupIssues = []
        credentials = [:]
        error = nil
        errorField = nil
    }

    /// Shows another mechanism's form, from "Log in a different way".
    private func select(_ other: AuthInfo) {
        mechanism = other
        step = nil
        showOtherMechanisms = false
        error = nil
        errorField = nil
        focused = other.fields.first?.name
    }

    private func logIn() {
        guard let auth = mechanism else { return }
        let shown = fields
        if let missing = shown.first(where: { $0.required && (credentials[$0.name] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }) {
            error = Self.missingMessage(missing)
            errorField = missing.name
            return
        }
        let requestId = step?.requestId
        run(fields: shown) {
            let values = Dictionary(uniqueKeysWithValues: shown.map { ($0.name, (credentials[$0.name] ?? "").trimmingCharacters(in: .whitespaces)) })
            switch try await model.api(url: address).login(mechanism: auth.mechanism, credentials: values, deviceName: deviceName(), requestId: requestId) {
            case .loggedIn(let response): finish(response)
            case .step(let next): show(next)
            }
        }
    }

    /// The message for a required field left empty.
    static func missingMessage(_ field: AuthField) -> String {
        // Labels can be questions, such as for security questions.
        field.label.hasSuffix("?") ? "Answer \u{201C}\(field.label)\u{201D}" : "Enter your \(field.label.lowercased())."
    }

    private func show(_ next: LoginStep) {
        // A field of a new step starts empty, even if an earlier form had one
        // with the same name.
        for field in next.fields { credentials[field.name] = nil }
        step = next
        focused = next.fields.first?.name
    }

    /// Leaves the login's later steps, and shows the mechanism's form again.
    private func startOver() {
        guard let current = step else { return }
        for field in current.fields { credentials[field.name] = nil }
        // Passwords are typed again, as for any failed login.
        for field in mechanism?.fields ?? [] where field.type == "password" { credentials[field.name] = nil }
        step = nil
        error = nil
        errorField = nil
    }

    private func finish(_ response: TokenResponse) {
        guard let discovery else { return }
        let id = model.saveLogin(url: address, info: discovery.site, token: response.token, userName: response.user.name,
                                 apiVersion: discovery.api?.version ?? 1)
        model.openSite(id)
        model.discovery = discovery
        model.user = response.user
        router.openFeed()
    }

    /// Runs a request, showing its error, if any.
    ///
    /// - Parameter fields: For a login form, its fields, so an error can mark
    ///   one.
    private func run(fields shown: [AuthField] = [], _ block: @escaping () async throws -> Void) {
        error = nil
        errorField = nil
        loading = true
        Task {
            do {
                try await block()
            } catch {
                let api = error as? APIError
                if api?.restart == true {
                    // The login can't go on, such as after too many wrong
                    // codes: back to the first form, with the site's message.
                    startOver()
                    self.error = userMessage(for: error)
                } else {
                    self.error = userMessage(for: error)
                    errorField = api?.field.flatMap { field in shown.isEmpty || shown.contains { $0.name == field } ? field : nil }
                }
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
