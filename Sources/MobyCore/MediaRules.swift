import Foundation

/// Checks picked photos and videos against the site's limits, and names them
/// for upload. See SPECIFICATIONS.md section 6, "Picking and checking".
public enum MediaRules {

    public struct Checked: Equatable, Sendable {
        /// "image" or "video".
        public var type: String
        /// The name to upload as, with an extension from the actual type.
        public var filename: String
        /// Whether the photo must be converted to JPEG before uploading.
        public var convertToJpeg: Bool
    }

    public struct Rejected: Error, LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
        public init(message: String) { self.message = message }
    }

    static let heicTypes: Set<String> = ["image/heic", "image/heif", "image/heic-sequence", "image/heif-sequence"]
    static let heicExtensions: Set<String> = ["heic", "heif"]

    /// Checks a picked file.
    ///
    /// - Parameters:
    ///   - originalName: The file's name, if known.
    ///   - mimeType: Its MIME type.
    ///   - preferredExtension: The usual extension for the MIME type.
    ///   - size: Its size in bytes, or nil if unknown.
    public static func check(originalName: String?, mimeType: String, preferredExtension: String?, size: Int64?,
                             discovery: Discovery) -> Result<Checked, Rejected> {
        let type = String(mimeType.split(separator: "/").first ?? "")
        guard type == "image" || type == "video" else { return .failure(Rejected(message: "Only photos and videos can be added.")) }
        let base = originalName.map { ($0 as NSString).deletingPathExtension }.flatMap { $0.isEmpty ? nil : $0 } ?? "upload"
        let nameExtension = originalName.map { ($0 as NSString).pathExtension.lowercased() } ?? ""

        // HEIC photos are converted when uploaded; only the JPEG must suit the site.
        if type == "image" && (heicTypes.contains(mimeType.lowercased()) || heicExtensions.contains(nameExtension)) {
            guard let jpeg = jpegExtension(discovery.media.image.extensions) else {
                return .failure(Rejected(message: "This photo needs to be converted to JPEG, but this site does not accept JPEG files."))
            }
            return .success(Checked(type: type, filename: "\(base).\(jpeg)", convertToJpeg: true))
        }

        // The site checks the extension, so name the file after its actual type.
        guard let ext = (preferredExtension ?? (nameExtension.isEmpty ? nil : nameExtension))?.lowercased() else {
            return .failure(Rejected(message: "This file's type could not be determined."))
        }
        let allowed = type == "image" ? discovery.media.image.extensions : discovery.media.video.extensions
        let normalized = ext == "jpeg" && !allowed.contains("jpeg") ? "jpg" : ext
        guard allowed.contains(normalized) else {
            return .failure(Rejected(message: "This site does not accept .\(ext) files. Allowed: \(allowed.joined(separator: ", "))."))
        }
        guard let size else { return .failure(Rejected(message: "This file's size could not be determined.")) }
        // Videos that are too large may be compressed when they are uploaded.
        if type == "image" && size > discovery.media.image.maxSize {
            return .failure(Rejected(message: "This photo is \(SiteAddress.formatSize(size)). The site accepts up to \(SiteAddress.formatSize(discovery.media.image.maxSize))."))
        }
        return .success(Checked(type: type, filename: "\(base).\(normalized)", convertToJpeg: false))
    }

    /// The extension to give a JPEG on a site, or nil if it accepts neither.
    public static func jpegExtension(_ allowed: [String]) -> String? {
        ["jpg", "jpeg"].first { allowed.contains($0) }
    }
}

/// Decides whether and how to compress a video, from estimates alone. See
/// SPECIFICATIONS.md section 6, "Video compression".
public enum VideoCompression {
    /// Videos over this size may be compressed by choice, even if they'd fit.
    public static let offerSize: Int64 = 200 * 1024 * 1024
    static let audioBitrate = 192_000.0
    static let safetyMargin = 0.93
    static let containerOverhead = 1.02
    static let worthwhileRatio = 0.8
    public static let maxAttempts = 3

    public enum Tier: Int, CaseIterable, Sendable {
        case p1080, p720
        public var label: String { self == .p1080 ? "1080p" : "720p" }
        public var shortSide: Int { self == .p1080 ? 1080 : 720 }
        var bitrate: Double { self == .p1080 ? 8_000_000 : 5_000_000 }
        var minBitrate: Double { self == .p1080 ? 3_000_000 : 1_500_000 }
    }

    /// A video's duration, and its width and height as displayed.
    public struct Info: Equatable, Sendable {
        public var duration: Double
        public var width: Int
        public var height: Int
        public init(duration: Double, width: Int, height: Int) {
            self.duration = duration
            self.width = width
            self.height = height
        }
    }

    public struct Plan: Equatable, Sendable {
        public var tier: Tier
        public var width: Int
        public var height: Int
        /// Whether the output is smaller than the original.
        public var scale: Bool
        public var videoBitrate: Int
        public var estimatedSize: Int64
    }

    public enum Decision: Equatable, Sendable {
        case uploadOriginal
        case compress(Plan)
        case offer(originalSize: Int64, plan: Plan)
        /// `triedCompressing`: whether no compression would be enough.
        case reject(triedCompressing: Bool)
    }

    /// Decides what to do with a video. `info` is nil if it can't be
    /// compressed (unreadable, or the site doesn't accept MP4).
    public static func decide(size: Int64, info: Info?, maxSize: Int64) -> Decision {
        if size > maxSize {
            guard let info else { return .reject(triedCompressing: false) }
            return plan(info, maxSize: maxSize).map { .compress($0) } ?? .reject(triedCompressing: true)
        }
        guard size > offerSize, let info, let plan = plan(info, maxSize: maxSize) else { return .uploadOriginal }
        return Double(plan.estimatedSize) < Double(size) * worthwhileRatio ? .offer(originalSize: size, plan: plan) : .uploadOriginal
    }

    /// Finds the largest resolution that fits, or nil if none would.
    /// `overshoot` is how much larger than estimated earlier results were.
    public static func plan(_ info: Info, maxSize: Int64, overshoot: Double = 1.0) -> Plan? {
        guard info.duration > 0, info.width > 0, info.height > 0 else { return nil }
        let available = Double(maxSize) * safetyMargin / overshoot / containerOverhead * 8 / info.duration - audioBitrate
        let shortSide = min(info.width, info.height)
        let tiers = Tier.allCases.filter { tier in
            tier == Tier.allCases.last! || shortSide > Tier.allCases[tier.rawValue + 1].shortSide
        }
        for tier in tiers where available >= tier.minBitrate {
            let bitrate = min(tier.bitrate, available.rounded(.down))
            let (width, height) = outputSize(width: info.width, height: info.height, shortSide: tier.shortSide)
            let estimate = (bitrate + audioBitrate) * info.duration / 8 * containerOverhead * overshoot
            return Plan(tier: tier, width: width, height: height, scale: width != info.width || height != info.height,
                        videoBitrate: Int(bitrate), estimatedSize: Int64(estimate.rounded()))
        }
        return nil
    }

    /// Scales dimensions down to a short side, keeping them even for encoders.
    public static func outputSize(width: Int, height: Int, shortSide: Int) -> (Int, Int) {
        func even(_ v: Int) -> Int { v - v % 2 }
        let shorter = min(width, height)
        if shorter <= shortSide { return (even(width), even(height)) }
        let scale = Double(shortSide) / Double(shorter)
        return (even(Int((Double(width) * scale).rounded())), even(Int((Double(height) * scale).rounded())))
    }
}
