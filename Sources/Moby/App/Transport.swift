import Foundation
import MobyCore

/// Sends the API's requests with URLSession, with the timeouts from
/// SPECIFICATIONS.md section 2.
final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = URLSessionTransport()

    let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        // Large videos on slow connections take a while to upload.
        config.timeoutIntervalForResource = 30 * 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    func send(_ request: URLRequest, bodyFile: URL?, followRedirects: Bool,
              progress: (@Sendable (Double) -> Void)?) async throws -> (Data, HTTPURLResponse) {
        let delegate = TaskDelegate(followRedirects: followRedirects, onProgress: progress)
        let (data, response): (Data, URLResponse)
        if let bodyFile {
            (data, response) = try await session.upload(for: request, fromFile: bodyFile, delegate: delegate)
        } else {
            (data, response) = try await session.data(for: request, delegate: delegate)
        }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// Reports upload progress, and follows redirects only when asked.
private final class TaskDelegate: NSObject, URLSessionTaskDelegate {
    let followRedirects: Bool
    let onProgress: (@Sendable (Double) -> Void)?
    init(followRedirects: Bool, onProgress: (@Sendable (Double) -> Void)?) {
        self.followRedirects = followRedirects
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let onProgress, totalBytesExpectedToSend > 0 else { return }
        onProgress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }

    /// Only the discovery request of a site being added follows redirects,
    /// and never from HTTPS to HTTP. Otherwise credentials or the token could
    /// be sent to another server, and URLSession would resend a redirected
    /// POST as a GET without its body. Not following the redirect returns it
    /// as the response, which MobyAPI reports as an error naming the site's
    /// new address.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let downgrade = task.originalRequest?.url?.scheme == "https" && request.url?.scheme != "https"
        completionHandler(followRedirects && !downgrade ? request : nil)
    }
}
