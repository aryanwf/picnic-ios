import Foundation

/// A semantic version such as "1.4.2" or "1.5.0-beta.2".
/// Numbers are compared one by one (a missing number counts as zero, so "1.2" == "1.2.0"), and a pre-release
/// sorts before the release it precedes ("1.5.0-beta" < "1.5.0"). A leading "v" and "+build" metadata are ignored.
struct SemanticVersion: Comparable, CustomStringConvertible {
    let numbers: [Int]
    let prerelease: String?
    let description: String

    init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        guard !text.isEmpty else { return nil }
        description = text
        if let plus = text.firstIndex(of: "+") {
            text = String(text[..<plus])
        }
        var pre: String?
        if let dash = text.firstIndex(of: "-") {
            let suffix = String(text[text.index(after: dash)...])
            pre = suffix.isEmpty ? nil : suffix
            text = String(text[..<dash])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 6 else { return nil }
        var values: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else { return nil }
            values.append(value)
        }
        numbers = values
        prerelease = pre
    }

    private var normalized: [Int] {
        var trimmed = numbers
        while trimmed.count > 1, trimmed.last == 0 {
            trimmed.removeLast()
        }
        return trimmed
    }

    static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        lhs.normalized == rhs.normalized && lhs.prerelease == rhs.prerelease
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let count = max(lhs.numbers.count, rhs.numbers.count)
        for index in 0..<count {
            let left = index < lhs.numbers.count ? lhs.numbers[index] : 0
            let right = index < rhs.numbers.count ? rhs.numbers[index] : 0
            if left != right { return left < right }
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (.some, nil): return true
        case (nil, .some): return false
        case let (.some(left), .some(right)):
            return left.compare(right, options: .numeric) == .orderedAscending
        }
    }
}

/// The running app's version, read from its Info.plist.
/// Inside LiveContainer, `Bundle.main` is the guest bundle, so this is Picnic's own version.
enum LocalVersion {
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }

    static var buildNumber: Int? {
        Int(build.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static var display: String { "\(version) (\(build))" }
}

enum VersionComparison {
    /// True when (remoteVersion, remoteBuild) is newer than (localVersion, localBuild):
    /// the semantic version decides first, then the build number.
    static func isRemoteNewer(remoteVersion: String, remoteBuild: Int, localVersion: String, localBuild: String) -> Bool {
        let local = SemanticVersion(localVersion)
        let remote = SemanticVersion(remoteVersion)
        if let local, let remote {
            if remote > local { return true }
            if remote < local { return false }
        } else if remoteVersion != localVersion {
            // Unparseable version strings: fall back to a numeric string compare.
            return remoteVersion.compare(localVersion, options: .numeric) == .orderedDescending
        }
        guard let localBuildNumber = Int(localBuild.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return localBuild.compare(String(remoteBuild), options: .numeric) == .orderedAscending
        }
        return remoteBuild > localBuildNumber
    }
}
