import AVKit
import MobyCore
import PhotosUI
import SwiftUI
import UIKit

/// The post editor. See specifications.md, "Post editor".
struct EditorView: View {
    let postId: Int64?
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var editor: EditorModel?

    var body: some View {
        Group {
            if let editor {
                EditorForm(editor: editor, onSaved: saved)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(postId == nil ? "New post" : "Edit post")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if editor == nil {
                let created = EditorModel(model: model, postId: postId)
                editor = created
                await created.load()
            }
        }
    }

    private func saved() {
        if let postId {
            router.postEdited = (postId, (router.postEdited?.version ?? 0) + 1)
        } else {
            router.postSaved += 1
        }
        router.path.removeLast()
    }
}

private struct EditorForm: View {
    @Bindable var editor: EditorModel
    let onSaved: () -> Void
    @State private var picked: [PhotosPickerItem] = []
    @State private var altItem: EditorMedia?
    @State private var viewItem: EditorMedia?

    var body: some View {
        Group {
            if editor.loading {
                ProgressView()
            } else if let loadError = editor.loadError {
                VStack(spacing: 12) {
                    Text(editor.isEditing ? "This post couldn't be loaded." : "The editor couldn't be loaded.").font(.headline)
                    Text(loadError).foregroundStyle(.secondary)
                    Button("Try again") { Task { await editor.load() } }
                }
                .padding()
            } else if let discovery = editor.discovery {
                form(discovery)
            }
        }
        .toolbar {
            // The description is multi-line, so Return can't close the keyboard.
            // Not while editing alt text, whose sheet has its own Done.
            if altItem == nil {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { if await editor.save() { onSaved() } }
                } label: { ButtonLabel(text: editor.isEditing ? "Save" : "Post", loading: editor.saving) }
                    .buttonStyle(.mobyProminent)
                    .disabled(!editor.canSave)
            }
        }
        .overlay(alignment: .bottom) { if let error = editor.error { Toast(text: error) { editor.error = nil } } }
        .sheet(item: $altItem) { item in
            AltTextSheet(item: item, maxLength: editor.discovery?.limits.maxAltLength ?? 2000)
        }
        .fullScreenCover(item: $viewItem) { item in MediaViewer(item: item) }
        .alert("Compress this video?", isPresented: Binding(get: { editor.compressionOffer != nil }, set: { _ in })) {
            Button("Compress") { editor.answerCompressionOffer(true) }
            Button("Upload original") { editor.answerCompressionOffer(false) }
        } message: {
            if let offer = editor.compressionOffer {
                Text("This video is \(SiteAddress.formatSize(offer.originalSize)). Compressing it to \(offer.plan.tier.label) should make it about \(SiteAddress.formatSize(offer.plan.estimatedSize)), so it uploads faster, with some loss of quality.")
            }
        }
    }

    private func form(_ discovery: Discovery) -> some View {
        Form {
            Section {
                // A label that stays visible once the user types, like the
                // Android app's.
                VStack(alignment: .leading, spacing: 6) {
                    Text("What's happening?")
                        .font(.caption)
                        .foregroundStyle(editor.errorField == "description" ? Color.red : .secondary)
                        .accessibilityHidden(true)
                    TextField("What's happening?", text: $editor.description, prompt: Text(""), axis: .vertical)
                        .lineLimit(4...)
                        .accessibilityIdentifier("description")
                }
                .listRowBackground(editor.errorField == "description" ? Color.red.opacity(0.1) : nil)
                if editor.descriptionIsRaw {
                    Text("This post has formatting, so it is edited as HTML.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            mediaSection
            if discovery.features.tags { tagsSection }
            Section {
                // The date speaks for itself; "Date" is still read by VoiceOver.
                HStack(spacing: 12) {
                    Image(systemName: "calendar").foregroundStyle(Color.mobyAction).accessibilityHidden(true)
                    DatePicker("Date", selection: $editor.date).labelsHidden()
                    Spacer(minLength: 0)
                }
            }
            if discovery.features.location { locationSection(showName: discovery.features.locationName) }
            Section {
                Toggle(isOn: Binding(
                    get: { editor.canPublish ? editor.published : !editor.published },
                    set: { editor.published = editor.canPublish ? $0 : !$0 }
                )) {
                    VStack(alignment: .leading) {
                        Text(editor.canPublish ? "Published" : "Save as draft")
                        Text(editor.statusLocked ? "A site administrator needs to publish this post."
                             : editor.canPublish ? "Turn off to save as a draft." : "Drafts are not shown on the site.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .tint(.mobyAccent)
                .disabled(editor.statusLocked)
                .accessibilityIdentifier("status")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            // The "Include Location" setting: fill in new posts' location once.
            if editor.autoLocate && discovery.features.location {
                editor.autoLocate = false
                await editor.locate(automatic: true)
            }
        }
    }

    private var mediaSection: some View {
        Section {
            if !editor.media.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(editor.media.enumerated()), id: \.element.id) { index, item in
                            MediaTile(item: item, onRemove: { editor.remove(item) }, onRetry: { editor.retry(item) },
                                      onAlt: { altItem = item }, onView: { viewItem = item })
                                .contextMenu {
                                    if index > 0 { Button("Move earlier") { editor.move(item, by: -1) } }
                                    if index < editor.media.count - 1 { Button("Move later") { editor.move(item, by: 1) } }
                                }
                                .accessibilityAction(named: "Move earlier") { editor.move(item, by: -1) }
                                .accessibilityAction(named: "Move later") { editor.move(item, by: 1) }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            if editor.maxMedia > 0 {
                PhotosPicker(selection: $picked, maxSelectionCount: max(1, editor.maxMedia - editor.media.count),
                             matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
                    Label("Add photos or videos", systemImage: "plus")
                }
                .disabled(editor.media.count >= editor.maxMedia)
                .accessibilityIdentifier("addMedia")
                .onChange(of: picked) {
                    guard !picked.isEmpty else { return }
                    editor.add(picked)
                    picked = []
                }
            }
        } footer: {
            // Below the box, like the Tags hint, so it reads as a description.
            if editor.maxMedia > 0 {
                Text("\(editor.media.count) of \(editor.maxMedia)." + (editor.media.count > 1 ? " Touch and hold an item to move it." : ""))
            }
        }
    }

    private var tagsSection: some View {
        Section {
            let extraHashtags = editor.hashtags.filter { tag in !editor.tags.contains { Hashtags.same($0, tag) } }
            if !editor.tags.isEmpty || !extraHashtags.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(editor.tags, id: \.self) { tag in
                        Button { editor.tags.removeAll { $0 == tag } } label: {
                            Label(tag, systemImage: "xmark").labelStyle(TrailingIconLabel())
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                    // Hashtags are removed by editing the description.
                    ForEach(extraHashtags, id: \.self) { tag in
                        Text("#\(tag)").padding(.horizontal, 10).padding(.vertical, 6)
                            .foregroundStyle(.secondary)
                            .overlay(Capsule().stroke(.secondary.opacity(0.5)))
                            .accessibilityLabel("Tag \(tag), from a hashtag in the description")
                    }
                }
                .accessibilityIdentifier("tags")
            }
            HStack {
                TextField("Add a tag", text: $editor.tagInput)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { editor.addTag(editor.tagInput); editor.tagInput = "" }
                    .accessibilityIdentifier("tagInput")
                if !editor.tagInput.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { editor.addTag(editor.tagInput); editor.tagInput = "" } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add tag")
                }
            }
            ForEach(editor.tagSuggestions, id: \.self) { suggestion in
                Button(suggestion) { editor.addTag(suggestion); editor.tagInput = "" }
            }
        } header: {
            SectionHeading("Tags", systemImage: "number")
        } footer: {
            Text("Hashtags in the description, like #hiking, are added as tags too.")
        }
    }

    private func locationSection(showName: Bool) -> some View {
        Section {
            if showName {
                // A label that stays visible, like the description's.
                VStack(alignment: .leading, spacing: 6) {
                    Text("Place name")
                        .font(.caption)
                        .foregroundStyle(editor.errorField == "location.name" ? Color.red : .secondary)
                        .accessibilityHidden(true)
                    TextField("Place name", text: $editor.locationName, prompt: Text(""))
                }
                .listRowBackground(editor.errorField == "location.name" ? Color.red.opacity(0.1) : nil)
            }
            // Coordinates come only from the device, so they aren't shown.
            // A row like "Add photos or videos": an icon and the action.
            Button {
                Task { await editor.locate(automatic: false) }
            } label: {
                if editor.locating {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Finding location…")
                    }
                } else {
                    Label("Use current location", systemImage: "location.fill")
                }
            }
            .disabled(editor.locating)
        } header: {
            HStack {
                SectionHeading(title: "Location") { LocationMarker() }
                Spacer()
                Button("Clear") { editor.clearLocation() }.font(.subheadline).textCase(nil)
            }
        }
    }
}

private struct MediaTile: View {
    let item: EditorMedia
    let onRemove: () -> Void
    let onRetry: () -> Void
    let onAlt: () -> Void
    let onView: () -> Void

    var body: some View {
        VStack {
            ZStack {
                Rectangle().fill(Color(.secondarySystemBackground))
                if let url = item.previewURL {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { EmptyView() }
                }
                if item.isVideo { Image(systemName: "play.fill").font(.title).foregroundStyle(.white).accessibilityLabel("Video") }
                if item.error != nil {
                    Color.black.opacity(0.65)
                    VStack {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.white)
                        Button("Retry", action: onRetry).foregroundStyle(.white)
                    }
                } else if item.isUploading {
                    VStack {
                        Spacer()
                        if item.compressing { Text("Compressing").font(.caption).foregroundStyle(.white) }
                        ProgressView(value: item.progress).padding(8)
                    }
                }
            }
            .frame(width: 120, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onTapGesture(perform: onView)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(item.alt.isEmpty ? (item.isVideo ? "Play video" : "View photo") : item.alt)
            .overlay(alignment: .topLeading) {
                Button(action: onAlt) {
                    HStack(spacing: 2) {
                        Text("Alt")
                        if !item.alt.trimmingCharacters(in: .whitespaces).isEmpty { Image(systemName: "checkmark") }
                    }
                    .font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .touchTarget()
                }
                .accessibilityLabel(item.alt.isEmpty ? "Add alt text" : "Edit alt text")
            }
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(Color.black.opacity(0.55), in: Circle())
                        .touchTarget()
                }
                .accessibilityLabel("Remove")
            }
            if let error = item.error {
                Text(error).font(.caption).foregroundStyle(.red).frame(width: 140)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Edits a photo or video's alt text. The field is focused straight away, and
/// the text is kept however the sheet closes, unless Cancel is tapped.
private struct AltTextSheet: View {
    @Bindable var item: EditorMedia
    let maxLength: Int
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var cancelled = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextField("Describe this for people who can't see it", text: $text, axis: .vertical)
                .lineLimit(3...6)
                .focused($focused)
                .padding(12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .frame(maxHeight: .infinity, alignment: .top)
                .onChange(of: text) { if text.count > maxLength { text = String(text.prefix(maxLength)) } }
                .accessibilityIdentifier("altText")
                .navigationTitle("Alt text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            cancelled = true
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .onAppear {
            text = item.alt
            focused = true
        }
        // Saved however the sheet closes (Done, or swiping it down), unless
        // the user cancelled.
        .onDisappear { if !cancelled { item.alt = text } }
        // Just tall enough for the field, so it sits right above the keyboard.
        .presentationDetents([.height(135)])
        .presentationDragIndicator(.visible)
    }
}

/// Shows a photo or plays a video full screen.
private struct MediaViewer: View {
    let item: EditorMedia
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            let source = item.localFile ?? item.media.flatMap { URL(string: $0.url) }
            if let source {
                if item.isVideo {
                    VideoPlayer(player: player).onAppear {
                        player = AVPlayer(url: source)
                        player?.play()
                    }
                    .onDisappear { player?.pause() }
                } else {
                    AsyncImage(url: source) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel(item.alt)
                }
            } else {
                Text("This item can't be shown.").foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").foregroundStyle(.white).padding(12).background(Color.black.opacity(0.4), in: Circle())
            }
            .padding()
            .accessibilityLabel("Close")
        }
    }
}

private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon.font(.caption) }
    }
}

/// Lays out views in rows, wrapping as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
