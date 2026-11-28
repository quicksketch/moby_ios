import AVFoundation
import CoreLocation
import Foundation
import ImageIO
import MobyCore
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A photo or video in the editor, uploaded or being uploaded.
@MainActor
@Observable
final class EditorMedia: Identifiable {
    let id = UUID()
    let type: String
    /// The picked file, copied into the app's temporary folder.
    var localFile: URL?
    var media: Media?
    var progress = 0.0
    var error: String?
    var alt: String
    var compressing = false
    /// Set when the user declines compression, so retrying doesn't ask again.
    var keepOriginal = false
    var task: Task<Void, Never>?
    fileprivate var checked: MediaRules.Checked?
    fileprivate var thumbnail: ThumbnailImage?

    init(type: String, localFile: URL?, existing: Media? = nil) {
        self.type = type
        self.localFile = localFile
        media = existing
        alt = existing?.alt ?? ""
    }

    var isUploading: Bool { media == nil && error == nil }
    var isVideo: Bool { type == "video" }
    /// The local file while it's here, then the site's thumbnail, or a photo
    /// without one at full size.
    var previewURL: URL? {
        if let localFile, !isVideo { return localFile }
        return (media?.thumbnail?.url ?? (isVideo ? nil : media?.url)).flatMap(URL.init(string:))
    }
}

/// Creates a new post, or edits an existing one. See SPECIFICATIONS.md,
/// "Post editor".
@MainActor
@Observable
final class EditorModel {
    let postId: Int64?
    private let model: AppModel
    var discovery: Discovery?
    var loading = true
    var saving = false
    var loadError: String?
    var error: String?
    /// The API property an error applies to, such as "location.latitude".
    var errorField: String?

    /// The description's text, without formatting. Hashtags are found in it.
    var description = ""
    /// How the description is edited. See SPECIFICATIONS.md section 8.
    enum DescriptionMode { case plain, formatted, raw }
    var descriptionMode = DescriptionMode.plain
    /// The description with its formatting, in formatted mode.
    var richDescription = RichDocument()
    /// Whether the description contains markup the editor can't show, so it
    /// is edited as HTML.
    var descriptionIsRaw: Bool { descriptionMode == .raw }
    var date = Date()
    var locationName = ""
    var latitude = ""
    var longitude = ""
    var published: Bool
    var canPublish = false
    /// Whether the user is editing a draft only an administrator can publish.
    var statusLocked = false
    var media: [EditorMedia] = []
    /// Tags the user added. Hashtags in the description are tags too.
    var tags: [String] = []
    var tagInput = "" { didSet { onTagInput(oldValue) } }
    var tagSuggestions: [String] = []
    private var suggestTask: Task<Void, Never>?
    var locating = false
    /// Fill in the device's location once, for new posts, per the setting.
    var autoLocate: Bool
    /// Stays the same across retries, so the post is never created twice.
    private let clientId = UUID().uuidString

    init(model: AppModel, postId: Int64?) {
        self.model = model
        self.postId = postId
        let settings = model.currentId.map(model.settings) ?? SiteSettings()
        published = postId != nil || settings.publishByDefault
        autoLocate = postId == nil && settings.includeLocation
    }

    var isEditing: Bool { postId != nil }

    /// Called as the formatted description changes.
    func setRichDescription(_ document: RichDocument) {
        richDescription = document
        description = document.plainText
    }
    var hashtags: [String] { Hashtags.find(description) }
    var maxMedia: Int { discovery?.limits.maxMediaPerPost ?? 0 }
    var maxTags: Int { discovery?.limits.maxTagsPerPost ?? 0 }
    var canSave: Bool { !loading && !saving && loadError == nil && discovery != nil }

    func load() async {
        loading = true
        loadError = nil
        do {
            let discovery = try await model.requireDiscovery()
            self.discovery = discovery
            descriptionMode = discovery.description.richTags.offersFormatting ? .formatted : .plain
            canPublish = try await model.requireUser().permissions.publish
            if let postId { try await loadPost(postId) }
        } catch {
            loadError = userMessage(for: error)
        }
        loading = false
    }

    private func loadPost(_ id: Int64) async throws {
        let post = try await model.api().getPost(id)
        let info = discovery?.description ?? DescriptionInfo()
        if descriptionMode == .formatted {
            if let document = RichText.editable(post.description, tags: info.richTags) {
                setRichDescription(document)
            } else {
                descriptionMode = .raw
                description = post.description
            }
        } else {
            let editable = HtmlText.toEditable(post.description, isHtml: info.html)
            description = editable.text
            descriptionMode = editable.raw ? .raw : .plain
        }
        date = IsoDates.parse(post.date) ?? date
        locationName = post.location?.name ?? ""
        latitude = post.location?.latitude.map { String($0) } ?? ""
        longitude = post.location?.longitude.map { String($0) } ?? ""
        published = post.status == "published"
        statusLocked = !published && !canPublish
        // Tags from hashtags are shown from the description, so removing the
        // hashtag removes the tag.
        let fromDescription = Hashtags.find(description)
        tags = post.tags.filter { tag in !fromDescription.contains { Hashtags.same($0, tag) } }
        media = post.media.map { EditorMedia(type: $0.type ?? "image", localFile: nil, existing: $0) }
    }

    // MARK: - Media

    /// Adds picked photos and videos, uploading each one immediately.
    func add(_ items: [PhotosPickerItem]) {
        let room = maxMedia - media.count
        if items.count > room {
            error = maxMedia == 0
                ? "This site doesn't accept photos or videos from the app yet."
                : "A post may have up to \(maxMedia) photos and videos. Only the first \(max(room, 0)) were added."
        }
        for item in items.prefix(max(room, 0)) {
            let type = item.supportedContentTypes.first
            let isVideo = type?.conforms(to: .movie) == true
            let entry = EditorMedia(type: isVideo ? "video" : "image", localFile: nil)
            media.append(entry)
            entry.task = Task { await self.prepare(entry, item: item, type: type) }
        }
    }

    private func prepare(_ entry: EditorMedia, item: PhotosPickerItem, type: UTType?) async {
        do {
            // Load as a file, so large videos are never held in memory.
            guard let picked = try await item.loadTransferable(type: PickedFile.self) else {
                throw MediaRules.Rejected(message: "This file could not be opened.")
            }
            entry.localFile = picked.url
            let fileType = UTType(filenameExtension: picked.url.pathExtension) ?? type
            let mime = fileType?.preferredMIMEType ?? (entry.isVideo ? "video/quicktime" : "image/jpeg")
            let size = (try? picked.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            guard let discovery else { return }
            let checked = try MediaRules.check(originalName: picked.originalName, mimeType: mime,
                                               preferredExtension: fileType?.preferredFilenameExtension, size: size, discovery: discovery).get()
            entry.checked = checked
            await upload(entry)
        } catch {
            if media.contains(where: { $0 === entry }) {
                // Files that can't be used at all aren't added.
                media.removeAll { $0 === entry }
                self.error = userMessage(for: error)
            }
        }
    }

    func retry(_ entry: EditorMedia) {
        entry.error = nil
        entry.task = Task { await upload(entry) }
    }

    private func upload(_ entry: EditorMedia) async {
        guard let discovery, let checked = entry.checked, let file = entry.localFile else { return }
        entry.progress = 0
        do {
            var uploadURL = file
            var mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            if checked.convertToJpeg {
                uploadURL = try ImageConversion.jpeg(from: file, maxSize: discovery.media.image.maxSize)
                mime = "image/jpeg"
            }
            if entry.isVideo {
                if let compressed = try await prepareVideo(entry, file: file, checked: checked, discovery: discovery) {
                    uploadURL = compressed
                    mime = "video/mp4"
                }
                if let info = discovery.media.video.thumbnail, entry.thumbnail == nil {
                    entry.thumbnail = await VideoThumbnails.create(file, baseName: (checked.filename as NSString).deletingPathExtension, info: info,
                                                                  maxSize: discovery.media.image.maxSize)
                }
            }
            let progress: @Sendable (Double) -> Void = { value in Task { @MainActor in entry.progress = value } }
            let filename = mime == "video/mp4" ? (checked.filename as NSString).deletingPathExtension + ".mp4" : checked.filename
            entry.media = try await model.api().uploadMedia(UploadFile(url: uploadURL, filename: filename, mimeType: mime),
                                                           alt: entry.alt, thumbnail: entry.thumbnail, progress: progress)
            if uploadURL != file { try? FileManager.default.removeItem(at: uploadURL) }
        } catch is CancellationError {
        } catch {
            entry.error = userMessage(for: error)
        }
    }

    /// An offer to compress a large video that the user hasn't answered yet.
    var compressionOffer: (entry: EditorMedia, originalSize: Int64, plan: VideoCompression.Plan)?
    private var offerAnswer: CheckedContinuation<Bool, Never>?

    func answerCompressionOffer(_ compress: Bool) {
        compressionOffer = nil
        offerAnswer?.resume(returning: compress)
        offerAnswer = nil
    }

    /// Compresses a video if it is too large for the site, or if it is large
    /// and the user chooses to. Returns the compressed file, or nil to upload
    /// the original.
    private func prepareVideo(_ entry: EditorMedia, file: URL, checked: MediaRules.Checked, discovery: Discovery) async throws -> URL? {
        if entry.keepOriginal { return nil }
        let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let maxSize = discovery.media.video.maxSize
        // Compressed videos are always MP4.
        let info = discovery.media.video.extensions.contains("mp4") ? await VideoCompressor.info(file) : nil
        let plan: VideoCompression.Plan
        switch VideoCompression.decide(size: size, info: info, maxSize: maxSize) {
        case .uploadOriginal:
            return nil
        case .compress(let p):
            plan = p
        case .reject(let tried):
            throw MediaRules.Rejected(message: "This video is \(SiteAddress.formatSize(size)). The site accepts up to \(SiteAddress.formatSize(maxSize))" + (tried ? ", and compressing it to 720p wouldn't be enough." : "."))
        case .offer(let originalSize, let p):
            // One offer at a time; others wait their turn.
            while compressionOffer != nil { try await Task.sleep(for: .milliseconds(200)) }
            let compress = await withCheckedContinuation { continuation in
                offerAnswer = continuation
                compressionOffer = (entry, originalSize, p)
            }
            if !compress {
                entry.keepOriginal = true
                return nil
            }
            plan = p
        }
        entry.compressing = true
        defer { entry.compressing = false }
        // The estimate is close but not exact, so check the result, and try
        // again allowing for how far off it was.
        var attempt: VideoCompression.Plan? = plan
        var overshoot = 1.0
        for _ in 0..<VideoCompression.maxAttempts {
            guard let current = attempt, let info else { break }
            entry.progress = 0
            let out = try await VideoCompressor.compress(file, plan: current) { value in Task { @MainActor in entry.progress = value } }
            let outSize = Int64((try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if outSize <= maxSize { return out }
            overshoot *= Double(outSize) / Double(current.estimatedSize)
            try? FileManager.default.removeItem(at: out)
            attempt = VideoCompression.plan(info, maxSize: maxSize, overshoot: overshoot)
        }
        throw MediaRules.Rejected(message: "This video couldn't be compressed to fit the site's limit of \(SiteAddress.formatSize(maxSize)).")
    }

    func remove(_ entry: EditorMedia) {
        entry.task?.cancel()
        media.removeAll { $0 === entry }
        // Delete uploads not attached to a post yet. Attached media is removed
        // from the post when it is saved.
        if let uploaded = entry.media, uploaded.status == "pending" {
            let api = model.api()
            Task { try? await api.deleteMedia(uploaded.id) }
        }
    }

    func move(_ entry: EditorMedia, by offset: Int) {
        guard let from = media.firstIndex(where: { $0 === entry }), media.indices.contains(from + offset) else { return }
        media.swapAt(from, from + offset)
    }

    // MARK: - Tags

    /// A comma ends a tag and adds it. Suggestions are looked up once the
    /// user pauses typing.
    private func onTagInput(_ old: String) {
        guard tagInput != old else { return }
        if tagInput.contains(",") {
            let parts = tagInput.components(separatedBy: ",")
            parts.dropLast().forEach(addTag)
            tagInput = parts.last!.trimmingCharacters(in: .whitespaces)
            return
        }
        suggestTask?.cancel()
        let search = tagInput.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !search.isEmpty else { tagSuggestions = []; return }
        let api = model.api()
        suggestTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let found = try? await api.suggestTags(search) else { return }
            let existing = tags + hashtags
            tagSuggestions = found.filter { s in !existing.contains { Hashtags.same($0, s) } }
        }
    }

    /// Adds a tag unless the post already has it, and clears the field.
    func addTag(_ name: String) {
        let tag = Hashtags.clean([name]).first
        suggestTask?.cancel()
        tagSuggestions = []
        if !tagInput.isEmpty && !tagInput.contains(",") { tagInput = "" }
        guard let tag, !(tags + hashtags).contains(where: { Hashtags.same($0, tag) }) else { return }
        let maxLength = discovery?.limits.maxTagLength ?? .max
        if tag.count > maxLength {
            error = "Tags can be at most \(maxLength) characters."
        } else if tags.count + hashtags.count >= maxTags {
            error = "A post can have at most \(maxTags) tags."
        } else {
            tags.append(tag)
        }
    }

    // MARK: - Location

    /// Fills in the device's location. Automatic lookups fail silently and
    /// don't replace what the user typed meanwhile.
    func locate(automatic: Bool) async {
        locating = true
        let location = await DeviceLocation.current()
        locating = false
        if automatic && (!locationName.isEmpty || !latitude.isEmpty) { return }
        guard let location else {
            if !automatic { error = "Your location could not be found." }
            return
        }
        let features = discovery?.features
        if features?.locationName == true && features?.locationCoordinates == false && location.name == nil {
            if !automatic { error = "A place name could not be found for your location." }
            return
        }
        if let name = location.name { locationName = name }
        if features?.locationCoordinates == true {
            latitude = location.latitude.map { String($0) } ?? ""
            longitude = location.longitude.map { String($0) } ?? ""
        }
    }

    func clearLocation() {
        locationName = ""
        latitude = ""
        longitude = ""
    }

    // MARK: - Saving

    func save() async -> Bool {
        guard let discovery, canSave else { return false }
        error = nil
        errorField = nil
        if media.contains(where: \.isUploading) { error = "Wait for uploads to finish."; return false }
        if media.contains(where: { $0.error != nil }) { error = "Some uploads failed. Retry or remove them."; return false }
        if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && media.isEmpty {
            error = "Add a description, or a photo or video."
            errorField = "description"
            return false
        }
        guard let location = buildLocation() else { return false }
        // A tag still being typed is kept, as if the user had finished it.
        if !tagInput.trimmingCharacters(in: .whitespaces).isEmpty {
            addTag(tagInput)
            tagInput = ""
            if error != nil { return false }
        }
        let draft = PostDraft(
            description: descriptionMode == .formatted
                ? RichText.write(richDescription, tags: discovery.description.richTags)
                : HtmlText.fromEditable(description.trimmingCharacters(in: .whitespacesAndNewlines), raw: descriptionIsRaw, isHtml: discovery.description.html),
            date: IsoDates.format(date),
            location: location.name != nil || location.latitude != nil ? location : nil,
            media: media.compactMap { item in item.media.map { PostMediaItem(id: $0.id, alt: item.alt.trimmingCharacters(in: .whitespacesAndNewlines)) } },
            published: canPublish || !published ? published : nil,
            tags: discovery.features.tags ? tags : nil
        )
        saving = true
        defer { saving = false }
        do {
            if let postId {
                _ = try await model.api().updatePost(postId, PostRequests.update(draft))
            } else {
                _ = try await model.api().createPost(PostRequests.create(clientId: clientId, draft: draft))
            }
            return true
        } catch {
            self.error = userMessage(for: error)
            errorField = (error as? APIError)?.field
            return false
        }
    }

    /// Validates the location fields, or returns nil after setting an error.
    private func buildLocation() -> Location? {
        let features = discovery?.features
        let trimmedName = locationName.trimmingCharacters(in: .whitespaces)
        let name = features?.locationName == true && !trimmedName.isEmpty ? trimmedName : nil
        guard features?.locationCoordinates == true else { return Location(name: name) }
        let lat = latitude.trimmingCharacters(in: .whitespaces), lng = longitude.trimmingCharacters(in: .whitespaces)
        if lat.isEmpty != lng.isEmpty {
            error = "Enter both a latitude and a longitude, or neither."
            errorField = lat.isEmpty ? "location.latitude" : "location.longitude"
            return nil
        }
        if !lat.isEmpty, Double(lat).map({ (-90.0...90.0).contains($0) }) != true {
            error = "The latitude must be a number between -90 and 90."
            errorField = "location.latitude"
            return nil
        }
        if !lng.isEmpty, Double(lng).map({ (-180.0...180.0).contains($0) }) != true {
            error = "The longitude must be a number between -180 and 180."
            errorField = "location.longitude"
            return nil
        }
        return Location(name: name, latitude: Double(lat), longitude: Double(lng))
    }
}

/// A photo or video from the picker, copied to a temporary file.
struct PickedFile: Transferable {
    let url: URL
    let originalName: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent("\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedFile(url: copy, originalName: received.file.lastPathComponent)
        }
    }
}

/// Converts HEIC photos to JPEG, without metadata (GPS included).
enum ImageConversion {
    static func jpeg(from url: URL, maxSize: Int64) throws -> URL {
        let failed = MediaRules.Rejected(message: "This HEIC photo could not be converted to JPEG on this device.")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 100_000,
              ] as CFDictionary) else { throw failed }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        var size: Int64 = 0
        for quality in [0.9, 0.75, 0.6] {
            guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw failed }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw failed }
            size = Int64((try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if size <= maxSize { return out }
        }
        try? FileManager.default.removeItem(at: out)
        throw MediaRules.Rejected(message: "This photo is \(SiteAddress.formatSize(size)) as a JPEG. The site accepts up to \(SiteAddress.formatSize(maxSize)).")
    }
}

/// Makes thumbnails for videos from a frame 1 second in, or the midpoint of
/// short videos.
enum VideoThumbnails {
    /// - Parameter maxSize: The most bytes the site accepts for an image.
    static func create(_ url: URL, baseName: String, info: ThumbnailInfo, maxSize: Int64) async -> ThumbnailImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let time = duration > 0 && duration < 2 ? duration / 2 : 1
        guard let frame = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { return nil }
        let formats: [(String, UTType)] = [("jpg", .jpeg), ("jpeg", .jpeg), ("png", .png)]
        guard let (ext, type) = formats.first(where: { info.extensions.contains($0.0) }) else { return nil }
        for quality in [0.85, 0.7, 0.5] {
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(dest, frame, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { return nil }
            if Int64(data.length) <= maxSize {
                return ThumbnailImage(filename: "\(baseName).\(ext)", mimeType: type.preferredMIMEType ?? "image/jpeg", data: data as Data)
            }
            if type == .png { break }
        }
        return nil
    }
}

/// Finds the device's location quickly, with a place name when possible.
@MainActor
final class DeviceLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    static func current() async -> Location? {
        let finder = DeviceLocation()
        guard let fix = await finder.find() else { return nil }
        let round = { (v: Double) in (v * 1_000_000).rounded() / 1_000_000 }
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(fix).first
        let parts = [placemark?.locality ?? placemark?.subAdministrativeArea, placemark?.administrativeArea].compactMap { $0 }
        var unique: [String] = []
        for part in parts where !unique.contains(part) { unique.append(part) }
        return Location(name: unique.isEmpty ? nil : unique.joined(separator: ", "),
                        latitude: round(fix.coordinate.latitude), longitude: round(fix.coordinate.longitude))
    }

    private func find() async -> CLLocation? {
        manager.delegate = self
        // About 100 m is plenty, and much faster than GPS.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            Task {
                try? await Task.sleep(for: .seconds(15))
                self.finish(self.manager.location)
            }
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(nil)
            default: manager.requestLocation()
            }
        }
    }

    private func finish(_ location: CLLocation?) {
        continuation?.resume(returning: location)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted: finish(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in finish(locations.last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in finish(manager.location) }
    }
}
