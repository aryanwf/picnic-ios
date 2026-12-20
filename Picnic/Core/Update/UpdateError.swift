import Foundation

/// The steps of an in-app update, in order.
enum UpdateStep: Int, CaseIterable, Identifiable, Comparable {
    case preflight, download, verify, extract, validate, locate, install, relaunch

    var id: Int { rawValue }

    static func < (lhs: UpdateStep, rhs: UpdateStep) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .preflight: return "Check environment"
        case .download: return "Download"
        case .verify: return "Verify size and SHA-256"
        case .extract: return "Unpack"
        case .validate: return "Validate app"
        case .locate: return "Locate installed app"
        case .install: return "Swap in new version"
        case .relaunch: return "Restart LiveContainer"
        }
    }

    var systemImage: String {
        switch self {
        case .preflight: return "checklist"
        case .download: return "arrow.down.circle"
        case .verify: return "checkmark.shield"
        case .extract: return "shippingbox"
        case .validate: return "doc.text.magnifyingglass"
        case .locate: return "folder"
        case .install: return "arrow.triangle.swap"
        case .relaunch: return "arrow.clockwise"
        }
    }
}

/// Everything that can go wrong while checking for or installing an update, with a human message for each.
enum UpdateError: Error, Equatable, LocalizedError {
    case noToken
    case network(String)
    case unauthorized
    case notFound(String)
    case forbidden(String)
    case http(Int, String)
    case releaseIncomplete(String)
    case manifestInvalid(String)
    case sizeMismatch(expected: Int64, actual: Int64)
    case hashMismatch(expected: String, actual: String)
    case unzip(String)
    case invalidBundle(String)
    case bundleIDMismatch(expected: String, found: String)
    case versionMismatch(expected: String, found: String)
    case notInLiveContainer
    case multitaskMode
    case unexpectedLocation(String)
    case permissions(String)
    case swapFailed(String, rolledBack: Bool)
    case relaunchFailed
    case cancelled
    case fileSystem(String)

    var title: String {
        switch self {
        case .noToken: return "Connect GitHub first"
        case .network: return "Network problem"
        case .unauthorized: return "GitHub rejected the token"
        case .notFound: return "Release not found"
        case .forbidden: return "GitHub refused the request"
        case .http: return "GitHub returned an error"
        case .releaseIncomplete: return "Release is still publishing"
        case .manifestInvalid: return "Unreadable version.json"
        case .sizeMismatch: return "Download size mismatch"
        case .hashMismatch: return "Checksum mismatch"
        case .unzip: return "Couldn't unpack the IPA"
        case .invalidBundle: return "The download isn't a valid app"
        case .bundleIDMismatch: return "Wrong app in the download"
        case .versionMismatch: return "Unexpected version"
        case .notInLiveContainer: return "Not running in LiveContainer"
        case .multitaskMode: return "Multitask mode can't self-update"
        case .unexpectedLocation: return "Unexpected install location"
        case .permissions: return "No write access"
        case .swapFailed(_, let rolledBack): return rolledBack ? "Install failed, nothing changed" : "Install failed"
        case .relaunchFailed: return "Couldn't restart LiveContainer"
        case .cancelled: return "Update cancelled"
        case .fileSystem: return "File error"
        }
    }

    var message: String {
        switch self {
        case .noToken:
            return "Picnic's releases live in a private GitHub repo. Add a read-only GitHub token in Settings › Updates to check for and download updates."
        case .network(let detail):
            return "Picnic couldn't reach GitHub. Check your connection and try again. (\(detail))"
        case .unauthorized:
            return "GitHub answered 401 Unauthorized. The token is wrong, expired or revoked. Create a new fine-grained token and paste it in Settings › Updates."
        case .notFound(let what):
            return "GitHub answered 404 for \(what). Either the token can't see \(UpdateConfig.repoSlug) (give it read-only Contents access to that repo) or no release has been published yet."
        case .forbidden(let detail):
            return "GitHub answered 403. This is usually the API rate limit or a token without access to \(UpdateConfig.repoSlug). (\(detail))"
        case .http(let status, let what):
            return "GitHub answered HTTP \(status) for \(what). Try again in a moment."
        case .releaseIncomplete(let missing):
            return "The latest release has no \(missing) yet. CI is probably uploading a new build right now. Try again in a minute."
        case .manifestInvalid(let detail):
            return "version.json on the release couldn't be read. (\(detail))"
        case .sizeMismatch(let expected, let actual):
            return "The IPA is \(Self.bytes(actual)) but the release says \(Self.bytes(expected)). The download was incomplete or the release changed while downloading. Nothing was changed. Try again."
        case .hashMismatch(let expected, let actual):
            return "The IPA's SHA-256 doesn't match the release (expected \(expected.prefix(12))…, got \(actual.prefix(12))…). Nothing was changed. If CI just published a new build, try again."
        case .unzip(let detail):
            return "The IPA couldn't be unpacked. Nothing was changed. (\(detail))"
        case .invalidBundle(let detail):
            return "The downloaded app failed validation, so nothing was changed. (\(detail))"
        case .bundleIDMismatch(let expected, let found):
            return "Expected bundle ID \(expected) but found \(found). Picnic won't install a different app over itself. Nothing was changed."
        case .versionMismatch(let expected, let found):
            return "The IPA contains version \(found), but the release says \(expected). Nothing was changed. Try again in a minute."
        case .notInLiveContainer:
            return "In-app updates work only when Picnic runs inside LiveContainer (LC_HOME_PATH isn't set). Install the new IPA with the options below instead."
        case .multitaskMode:
            return "Picnic is running in LiveContainer's multitask window, which can't replace its own app folder and keeps stale app info in memory. Close the window, launch Picnic full screen from LiveContainer and update again, or use the options below."
        case .unexpectedLocation(let path):
            return "Picnic isn't in a LiveContainer Applications folder, so it won't touch its files. (\(path))"
        case .permissions(let detail):
            return "Picnic can't write to LiveContainer's Applications folder. Nothing was changed. (\(detail))"
        case .swapFailed(let detail, let rolledBack):
            return rolledBack
                ? "Moving the new version into place failed, and the previous version was restored. (\(detail))"
                : "Moving the new version into place failed and the previous version could not be restored automatically. Reinstall Picnic from the release in LiveContainer. (\(detail))"
        case .relaunchFailed:
            return "The update is installed, but LiveContainer couldn't be restarted automatically. Swipe LiveContainer away in the app switcher, open it again and tap Picnic. LiveContainer re-signs the new version on that launch."
        case .cancelled:
            return "The update was cancelled. Nothing was changed."
        case .fileSystem(let detail):
            return "A file operation failed. (\(detail))"
        }
    }

    var errorDescription: String? { message }

    var isRetryable: Bool {
        switch self {
        case .notInLiveContainer, .multitaskMode, .unexpectedLocation, .relaunchFailed, .bundleIDMismatch, .noToken:
            return false
        case .swapFailed(_, let rolledBack):
            return rolledBack
        default:
            return true
        }
    }

    /// True for token problems, so the UI can point at the token field.
    var isAuthProblem: Bool {
        switch self {
        case .noToken, .unauthorized, .notFound, .forbidden: return true
        default: return false
        }
    }

    /// Converts any error into an `UpdateError`.
    static func wrap(_ error: Error) -> UpdateError {
        if let error = error as? UpdateError { return error }
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return .cancelled }
            return .network(urlError.localizedDescription)
        }
        return .fileSystem(error.localizedDescription)
    }

    private static func bytes(_ value: Int64) -> String {
        "\(ByteCountFormatter.string(fromByteCount: value, countStyle: .file)) (\(value) bytes)"
    }
}
