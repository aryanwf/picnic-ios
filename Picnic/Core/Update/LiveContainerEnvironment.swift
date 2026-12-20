import Foundation
import ObjectiveC
import UIKit

enum LiveContainerStatus: Equatable {
    case notDetected
    case detected
    case multitask

    var title: String {
        switch self {
        case .notDetected: return "Not detected"
        case .detected: return "Detected"
        case .multitask: return "Multitask window"
        }
    }
}

/// Which LiveContainer Applications folder the running bundle lives in.
enum BundleLocation: String {
    /// `$LC_HOME_PATH/Documents/Applications`
    case privateApps = "Private (Documents/Applications)"
    /// `<app group>/LiveContainer/Applications` (shared apps, used by multiple LiveContainers)
    case sharedApps = "Shared (app group LiveContainer/Applications)"
    case unknown = "Unknown"
}

/// A snapshot of how and where Picnic is running. See livecontainer-notes.md for the details:
/// a guest runs inside LiveContainer's own process, `LC_HOME_PATH` is LiveContainer's real home, and
/// `Bundle.main.bundleURL` is the real `.../Applications/<folder>.app`.
struct LiveContainerEnvironment {
    let lcHomePath: String?
    let lpHomePath: String?
    let hasLCRuntime: Bool
    let isLiveProcessFlag: Bool
    let isSharedAppFlag: Bool
    let appGroupPath: String?
    let hostScheme: String
    let bundleURL: URL
    let runningBundleID: String?

    static func current() -> LiveContainerEnvironment {
        let environment = ProcessInfo.processInfo.environment
        return LiveContainerEnvironment(
            lcHomePath: environment["LC_HOME_PATH"].flatMap { $0.isEmpty ? nil : $0 },
            lpHomePath: environment["LP_HOME_PATH"].flatMap { $0.isEmpty ? nil : $0 },
            hasLCRuntime: NSClassFromString("LCSharedUtils") != nil,
            isLiveProcessFlag: LCRuntime.boolClassGetter("isLiveProcess"),
            isSharedAppFlag: LCRuntime.boolClassGetter("isSharedApp"),
            appGroupPath: LCRuntime.stringClassGetter("lcAppGroupPath"),
            hostScheme: LCRuntime.hostScheme,
            bundleURL: Bundle.main.bundleURL.resolvingSymlinksInPath(),
            runningBundleID: Bundle.main.bundleIdentifier
        )
    }

    var status: LiveContainerStatus {
        guard lcHomePath != nil else { return .notDetected }
        return (lpHomePath != nil || isLiveProcessFlag) ? .multitask : .detected
    }

    var applicationsFolder: URL { bundleURL.deletingLastPathComponent() }
    /// The bundle folder name, which LiveContainer calls `bundle-name` (e.g. "com.aryanwf.picnic.app").
    var bundleFolderName: String { bundleURL.lastPathComponent }
    /// Staging and backup folders sit next to the bundle and must not end in ".app", or LiveContainer lists them.
    var stagingFolder: URL { applicationsFolder.appendingPathComponent(".\(bundleFolderName).update", isDirectory: true) }
    var backupFolder: URL { applicationsFolder.appendingPathComponent(".\(bundleFolderName).previous", isDirectory: true) }
    var lcAppInfoURL: URL { bundleURL.appendingPathComponent("LCAppInfo.plist") }

    var location: BundleLocation {
        let parent = Self.normalize(applicationsFolder.path)
        if let lcHomePath, parent == Self.normalize(lcHomePath + "/Documents/Applications") {
            return .privateApps
        }
        if parent.hasSuffix("/LiveContainer/Applications") {
            if let appGroupPath, !appGroupPath.isEmpty {
                return parent == Self.normalize(appGroupPath + "/LiveContainer/Applications") ? .sharedApps : .unknown
            }
            return .sharedApps
        }
        return .unknown
    }

    var isApplicationsFolderWritable: Bool {
        FileManager.default.isWritableFile(atPath: applicationsFolder.path)
    }

    /// LiveContainer's per-app record for Picnic.
    func readLCAppInfo() -> [String: Any]? {
        guard let data = try? Data(contentsOf: lcAppInfoURL) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }

    /// True when LiveContainer's "Use LiveContainer's bundle ID" option rewrote Picnic's CFBundleIdentifier.
    func usesLCBundleID(_ info: [String: Any]?) -> Bool {
        (info?["doUseLCBundleId"] as? Bool) == true
    }

    /// Picnic's own bundle ID, even when LiveContainer runs it under LiveContainer's ID.
    func originalBundleID(_ info: [String: Any]?) -> String? {
        if usesLCBundleID(info) {
            return info?["LCOrignalBundleIdentifier"] as? String
        }
        return runningBundleID
    }

    /// Throws unless an in-place update is possible here.
    func requireSelfUpdatable() throws {
        guard lcHomePath != nil else { throw UpdateError.notInLiveContainer }
        if status == .multitask { throw UpdateError.multitaskMode }
        guard bundleURL.pathExtension == "app" else { throw UpdateError.unexpectedLocation(bundleURL.path) }
        guard location != .unknown else { throw UpdateError.unexpectedLocation(applicationsFolder.path) }
    }

    var summary: String {
        switch status {
        case .notDetected: return "not in LiveContainer"
        case .multitask: return "LiveContainer multitask (\(location.rawValue))"
        case .detected: return "LiveContainer (\(location.rawValue))"
        }
    }

    private static func normalize(_ path: String) -> String {
        var value = (path as NSString).standardizingPath
        if value.hasPrefix("/private/") {
            value.removeFirst("/private".count)
        }
        while value.count > 1, value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }
}

/// LiveContainer's ObjC helpers, reached through the runtime so nothing links against LiveContainer
/// and every call is a no-op outside it.
enum LCRuntime {
    static func stringClassGetter(_ name: String) -> String? {
        let selector = NSSelectorFromString(name)
        guard let method = class_getClassMethod(UserDefaults.self, selector) else { return nil }
        typealias Getter = @convention(c) (AnyClass, Selector) -> NSString?
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        return getter(UserDefaults.self, selector) as String?
    }

    static func boolClassGetter(_ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard let method = class_getClassMethod(UserDefaults.self, selector) else { return false }
        typealias Getter = @convention(c) (AnyClass, Selector) -> Bool
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        return getter(UserDefaults.self, selector)
    }

    /// "livecontainer", "livecontainer2", ... for the LiveContainer that is running Picnic.
    static var hostScheme: String {
        if let scheme = stringClassGetter("lcAppUrlScheme"), !scheme.isEmpty, scheme != "liveprocess" {
            return scheme
        }
        return "livecontainer"
    }

    /// Quits Picnic and reopens LiveContainer's app list through `+[LCSharedUtils launchToGuestAppWithURL:]`
    /// with `bundle-name=ui`. On success LiveContainer SIGKILLs this process, so the call does not return.
    /// Returns false when the helper isn't available (not in LiveContainer) or refuses.
    @MainActor
    static func launchToLiveContainerUI(scheme: String = LCRuntime.hostScheme) -> Bool {
        guard let utils: AnyClass = NSClassFromString("LCSharedUtils"),
              let url = URL(string: "\(scheme)://livecontainer-launch?bundle-name=ui") else { return false }
        let selector = NSSelectorFromString("launchToGuestAppWithURL:")
        guard let method = class_getClassMethod(utils, selector) else { return false }
        typealias Launch = @convention(c) (AnyClass, Selector, NSURL) -> Bool
        let launch = unsafeBitCast(method_getImplementation(method), to: Launch.self)
        return launch(utils, selector, url as NSURL)
    }
}
