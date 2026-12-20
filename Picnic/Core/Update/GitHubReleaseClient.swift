import Foundation

struct GitHubAsset: Decodable {
    let id: Int
    let name: String
    /// API URL. With `Accept: application/octet-stream` it redirects to a signed S3 download.
    let url: String
    let size: Int64?
    let browserDownloadURL: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, url, size
        case browserDownloadURL = "browser_download_url"
    }
}

struct GitHubRelease: Decodable {
    let tagName: String?
    let htmlURL: String?
    let assets: [GitHubAsset]

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case assets
    }
}

/// Removes the `Authorization` header when GitHub redirects an asset download to its storage host.
/// The signed S3 URL carries its own credentials and rejects requests that also send a token.
final class GitHubRedirectDelegate: NSObject, URLSessionTaskDelegate {
    @objc(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(GitHubClient.strippingAuthorizationIfNeeded(request))
    }
}

/// Talks to the GitHub REST API with the user's token.
struct GitHubClient {
    struct LatestRelease {
        let release: GitHubRelease
        let manifest: UpdateManifest
        let manifestData: Data
        /// API URL of the IPA asset (from the release, falling back to the manifest).
        let ipaAssetURL: URL

        var manifestJSON: String { String(data: manifestData, encoding: .utf8) ?? "<non-UTF-8 manifest>" }
    }

    let token: String

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: GitHubRedirectDelegate(), delegateQueue: nil)
    }()

    func request(_ url: URL, accept: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(UpdateConfig.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(UpdateConfig.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// GET /repos/{owner}/{repo}/releases/tags/latest
    func fetchRelease() async throws -> GitHubRelease {
        guard let url = UpdateConfig.releaseAPIURL else { throw UpdateError.manifestInvalid("Bad release URL") }
        let data = try await fetch(request(url, accept: "application/vnd.github+json"), context: "the \(UpdateConfig.releaseTag) release")
        do {
            return try JSONDecoder().decode(GitHubRelease.self, from: data)
        } catch {
            throw UpdateError.manifestInvalid("Release JSON: \(error.localizedDescription)")
        }
    }

    /// Fetches the release, then downloads and decodes `version.json` from it.
    func fetchLatest() async throws -> LatestRelease {
        let release = try await fetchRelease()
        guard let manifestAsset = release.assets.first(where: { $0.name == UpdateConfig.manifestAssetName }),
              let manifestURL = URL(string: manifestAsset.url) else {
            throw UpdateError.releaseIncomplete(UpdateConfig.manifestAssetName)
        }
        let data = try await fetch(request(manifestURL, accept: "application/octet-stream"), context: UpdateConfig.manifestAssetName)
        let manifest: UpdateManifest
        do {
            manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        } catch {
            throw UpdateError.manifestInvalid(Self.describe(decodingError: error))
        }
        let ipaURLString = release.assets.first(where: { $0.name == UpdateConfig.ipaAssetName })?.url ?? manifest.ipaAssetAPIURL
        guard let ipaURLString, let ipaURL = URL(string: ipaURLString) else {
            throw UpdateError.releaseIncomplete(UpdateConfig.ipaAssetName)
        }
        return LatestRelease(release: release, manifest: manifest, manifestData: data, ipaAssetURL: ipaURL)
    }

    /// Downloads a release asset to `destination` with progress.
    func downloadAsset(at url: URL, to destination: URL, progress: @escaping AssetDownloader.Progress) async throws -> URL {
        let downloader = AssetDownloader(destination: destination, onProgress: progress)
        return try await downloader.download(request(url, accept: "application/octet-stream"))
    }

    private func fetch(_ request: URLRequest, context: String) async throws -> Data {
        let result: (Data, URLResponse)
        do {
            result = try await Self.session.data(for: request)
        } catch {
            throw UpdateError.wrap(error)
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.network("No HTTP response for \(context)")
        }
        if let error = Self.error(forStatus: http.statusCode, context: context, body: data) {
            throw error
        }
        return data
    }

    // MARK: Helpers

    static func strippingAuthorizationIfNeeded(_ request: URLRequest) -> URLRequest {
        var redirected = request
        if redirected.url?.host?.lowercased() != UpdateConfig.apiHost {
            redirected.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        return redirected
    }

    /// nil for 2xx, otherwise the matching `UpdateError`.
    static func error(forStatus status: Int, context: String, body: Data? = nil) -> UpdateError? {
        switch status {
        case 200..<300:
            return nil
        case 401:
            return .unauthorized
        case 403, 429:
            return .forbidden(apiMessage(from: body) ?? "HTTP \(status)")
        case 404:
            return .notFound(context)
        default:
            return .http(status, context)
        }
    }

    private static func apiMessage(from body: Data?) -> String? {
        guard let body,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let message = object["message"] as? String else { return nil }
        return message
    }

    private static func describe(decodingError error: Error) -> String {
        guard let decodingError = error as? DecodingError else { return error.localizedDescription }
        switch decodingError {
        case .keyNotFound(let key, _): return "missing key \"\(key.stringValue)\""
        case .typeMismatch(_, let context): return "wrong type at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .valueNotFound(_, let context): return "null at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case .dataCorrupted(let context): return context.debugDescription
        @unknown default: return error.localizedDescription
        }
    }
}
