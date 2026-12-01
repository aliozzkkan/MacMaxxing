import Foundation

enum BoundedNetworkDownload {
    static func data(from url: URL, maximumBytes: Int, session: URLSession = .shared) async throws -> (Data, HTTPURLResponse) {
        guard url.scheme?.lowercased() == "https", maximumBytes > 0 else { throw URLError(.badURL) }
        let limiter = NetworkDownloadSizeLimit(maximumBytes: Int64(maximumBytes))
        let downloaded: (URL, URLResponse)
        do { downloaded = try await session.download(from: url, delegate: limiter) }
        catch {
            if limiter.exceeded { throw CocoaError(.fileReadTooLarge) }
            throw error
        }
        let (file, response) = downloaded
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url?.scheme?.lowercased() == "https" else { throw URLError(.badServerResponse) }
        guard !limiter.exceeded, http.expectedContentLength <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        try Task.checkCancellation()
        let data = try BoundedFileReader.read(file, maximumBytes: maximumBytes)
        return (data, http)
    }
}

final class NetworkDownloadSizeLimit: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let maximumBytes: Int64
    private var didExceed = false
    init(maximumBytes: Int64) { self.maximumBytes = maximumBytes }
    var exceeded: Bool { lock.lock(); defer { lock.unlock() }; return didExceed }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten > maximumBytes || totalBytesExpectedToWrite > maximumBytes else { return }
        lock.lock(); didExceed = true; lock.unlock()
        downloadTask.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }
}
