import Foundation

struct ReleaseVersion: Comparable, CustomStringConvertible {
    private let major: Int
    private let minor: Int
    private let patch: Int

    init?(_ value: String) {
        let version = value.hasPrefix("v") ? value.dropFirst() : value[...]
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]) else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
        guard version == description else { return nil }
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

struct ReleaseUpdate: Equatable {
    let version: ReleaseVersion
    let packageSize: Int
    let packageDigest: String?
    private static let repository = "MichaelHong/shunshou-pinyin"
    private static let releasesURL = URL(string: "https://github.com/\(repository)/releases")!
    private static let apiURL = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100")!

    var page: URL { Self.releasesURL.appendingPathComponent("tag/v\(version)") }
    var packageName: String { Self.packageName(for: version) }
    var packageURL: URL { Self.packageURL(for: version) }

    private static func packageName(for version: ReleaseVersion) -> String {
        "Shunshou-Pinyin-\(version)-macOS.pkg"
    }

    private static func packageURL(for version: ReleaseVersion) -> URL {
        releasesURL.appendingPathComponent("download/v\(version)/\(packageName(for: version))")
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
            let size: Int
            let browser_download_url: String
            let digest: String?
        }
        let tag_name: String
        let draft: Bool
        let published_at: String?
        let assets: [Asset]
    }

    static func newest(in data: Data, after installed: ReleaseVersion) throws -> Self? {
        let releases = try JSONDecoder().decode([Release].self, from: data)
        return releases.compactMap { release -> Self? in
            // Include published prereleases because the public macOS builds currently use that channel.
            guard !release.draft, release.published_at != nil, release.tag_name.hasPrefix("v"),
                  let version = ReleaseVersion(release.tag_name), version > installed else { return nil }
            guard let asset = release.assets.first(where: {
                $0.name == packageName(for: version) && $0.state == "uploaded" && $0.size > 0
                    && $0.browser_download_url == packageURL(for: version).absoluteString
            }) else { return nil }
            return Self(version: version, packageSize: asset.size, packageDigest: asset.digest)
        }.max { $0.version < $1.version }
    }

    static func anonymousSessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "Shunshou-Pinyin"]
        return configuration
    }

    static func check(after installed: ReleaseVersion) async throws -> Self? {
        let configuration = anonymousSessionConfiguration()
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: apiURL, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == "api.github.com" else {
            throw URLError(.badServerResponse)
        }
        return try newest(in: data, after: installed)
    }
}
