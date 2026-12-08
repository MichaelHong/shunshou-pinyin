import CoreServices
import CryptoKit
import Foundation

final class UpdateDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let update: ReleaseUpdate
    private let directory: URL?
    private let progress: @Sendable (Double) -> Void
    private let completion: @Sendable (Result<URL, Error>) -> Void
    // The session calls its delegate on a serial queue.
    private var savedFile: Result<URL, Error>?
    private var lastPercent = 0

    init(update: ReleaseUpdate, directory: URL?,
         progress: @escaping @Sendable (Double) -> Void,
         completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        self.update = update
        self.directory = directory
        self.progress = progress
        self.completion = completion
    }

    func start() -> URLSessionDownloadTask {
        let configuration = ReleaseUpdate.anonymousSessionConfiguration()
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let preferredURL = update.packageURL.appending(queryItems: [URLQueryItem(name: "download", value: "1")])
        let task = session.downloadTask(with: URLRequest(url: preferredURL, cachePolicy: .reloadIgnoringLocalCacheData))
        task.resume()
        return task
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.isGitHubAssetURL(request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let fraction = min(1, Double(totalBytesWritten) / Double(update.packageSize))
        let percent = Int(fraction * 100)
        if percent > lastPercent {
            lastPercent = percent
            progress(fraction)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        savedFile = Result {
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
                  Self.isGitHubAssetURL(response.url) else { throw URLError(.badServerResponse) }
            return try savePackage(at: location)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        completion(savedFile ?? .failure(error ?? URLError(.badServerResponse)))
    }

    private static func isGitHubAssetURL(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host else { return false }
        return ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host)
    }

    private func savePackage(at location: URL) throws -> URL {
        let data = try Data(contentsOf: location, options: .mappedIfSafe)
        guard data.count == update.packageSize, data.starts(with: [0x78, 0x61, 0x72, 0x21]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let digest = update.packageDigest, "sha256:\(SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined())" != digest {
            throw CocoaError(.fileReadCorruptFile)
        }

        let files = FileManager.default
        let destination = try directory ?? files.url(for: .downloadsDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
        var staging = destination.appendingPathComponent(".shunshou-download-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        try files.copyItem(at: location, to: staging)
        var attributes = URLResourceValues()
        attributes.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload,
            kLSQuarantineAgentNameKey as String: "顺手拼音",
            kLSQuarantineDataURLKey as String: update.packageURL,
            kLSQuarantineOriginURLKey as String: update.page
        ]
        try staging.setResourceValues(attributes)
        let name = (update.packageName as NSString).deletingPathExtension
        for number in 1...1000 {
            let filename = number == 1 ? update.packageName : "\(name) (\(number)).pkg"
            let file = destination.appendingPathComponent(filename)
            do {
                try files.moveItem(at: staging, to: file)
                return file
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}
