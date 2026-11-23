import Foundation

public enum SiteAddress {
    /// Adds "https://" if no scheme was entered, and removes trailing slashes.
    /// Returns nil for an empty address or one containing a space.
    public static func normalize(_ input: String) -> String? {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if trimmed.isEmpty || trimmed.contains(" ") { return nil }
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") ? trimmed : "https://" + trimmed
    }

    /// Whether a URL is on the site, by scheme, host and port, so the token is
    /// only ever sent there.
    public static func isSameSite(_ url: URL, site: URL) -> Bool {
        url.scheme?.lowercased() == site.scheme?.lowercased()
            && url.host?.lowercased() == site.host?.lowercased()
            && effectivePort(url) == effectivePort(site)
    }

    private static func effectivePort(_ url: URL) -> Int? {
        url.port ?? (url.scheme == "https" ? 443 : url.scheme == "http" ? 80 : nil)
    }

    /// Formats a byte count as "{n} bytes", "{n} KB", "{n.n} MB" or "{n.n} GB".
    public static func formatSize(_ bytes: Int64) -> String {
        let kb: Int64 = 1024, mb = kb * 1024, gb = mb * 1024
        if bytes >= gb { return String(format: "%.1f GB", Double(bytes) / Double(gb)) }
        if bytes >= mb { return String(format: "%.1f MB", Double(bytes) / Double(mb)) }
        if bytes >= kb { return "\(bytes / kb) KB" }
        return "\(bytes) bytes"
    }
}
