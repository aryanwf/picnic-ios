import Foundation

/// Every constant the self-updater needs, in one place. Change `owner` / `repo` here to point the updater
/// at a fork.
enum UpdateConfig {
    static let owner = "aryanwf"
    static let repo = "picnic-ios"
    /// The rolling release CI publishes on every push to main.
    static let releaseTag = "latest"
    static let manifestAssetName = "version.json"
    static let ipaAssetName = "Picnic.ipa"
    /// The bundle ID every downloaded build must carry.
    static let bundleID = "com.aryanwf.picnic"

    /// Automatic checks run at most this often.
    static let autoCheckInterval: TimeInterval = 6 * 60 * 60

    static let apiHost = "api.github.com"
    static let apiVersion = "2022-11-28"
    static let userAgent = "Picnic-iOS-Updater"

    static var repoSlug: String { "\(owner)/\(repo)" }

    static var releaseAPIURL: URL? {
        URL(string: "https://\(apiHost)/repos/\(owner)/\(repo)/releases/tags/\(releaseTag)")
    }

    /// Browser link to the release page. The repo is public, so it opens without signing in.
    static var releasePageURL: URL? {
        URL(string: "https://github.com/\(owner)/\(repo)/releases/tag/\(releaseTag)")
    }

    /// Public download link for a release asset. github.com redirects it to a signed storage URL; no auth needed.
    static func browserDownloadURLString(for assetName: String) -> String {
        "https://github.com/\(owner)/\(repo)/releases/download/\(releaseTag)/\(assetName)"
    }

    /// Public download link for the IPA. Used when the manifest has no `ipaURL`.
    static var browserIPAURLString: String { browserDownloadURLString(for: ipaAssetName) }

    /// Public download link for `version.json`, used for anonymous update checks.
    static var publicManifestURL: URL? { URL(string: browserDownloadURLString(for: manifestAssetName)) }

    /// Where to create an optional fine-grained personal access token.
    static var tokenCreationURL: URL? {
        URL(string: "https://github.com/settings/personal-access-tokens/new")
    }

    /// LiveContainer URL schemes (primary + "Multiple LiveContainers" copies).
    static let liveContainerSchemes = ["livecontainer", "livecontainer2", "livecontainer3"]

    enum Keychain {
        static let service = "com.aryanwf.picnic.github"
        static let account = "github-token"
    }

    enum Key {
        static let autoCheck = "update.autoCheck"
        static let lastCheck = "update.lastCheck"
        static let dismissedBanner = "update.dismissedBanner"
        static let pendingToast = "update.pendingToast"
        static let cachedManifest = "update.cachedManifest"
        static let runningNotes = "update.runningNotes"
    }
}
