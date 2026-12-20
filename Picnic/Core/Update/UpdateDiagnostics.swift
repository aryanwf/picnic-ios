import Foundation
import UIKit

/// Builds the "Copy details" report: environment, LiveContainer state, manifest and the full update log.
/// The GitHub token is never included.
@MainActor
enum UpdateDiagnostics {
    static func report(manager: UpdateManager) -> String {
        let environment = LiveContainerEnvironment.current()
        let lcInfo = environment.readLCAppInfo()
        let device = UIDevice.current
        var lines: [String] = []

        lines.append("Picnic update diagnostics")
        lines.append("Generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("")
        lines.append("## App")
        lines.append("Version: \(LocalVersion.display)")
        lines.append("Bundle ID (running): \(environment.runningBundleID ?? "<nil>")")
        lines.append("Expected bundle ID: \(UpdateConfig.bundleID)")
        lines.append("Bundle path: \(environment.bundleURL.path)")
        lines.append("Executable: \(Bundle.main.executablePath ?? "<nil>")")
        lines.append("Repo: \(UpdateConfig.repoSlug) @ \(UpdateConfig.releaseTag)")
        lines.append("Token: \(manager.hasToken ? "saved (\(manager.maskedToken ?? "?")), API with public fallback" : "none, anonymous public downloads")")
        lines.append("Auto-check: \(manager.autoCheckEnabled ? "on" : "off"), last check: \(manager.lastCheck.map { ISO8601DateFormatter().string(from: $0) } ?? "never")")
        lines.append("Check status: \(describe(manager.checkStatus))")
        lines.append("Install state: \(describe(manager.installState))")
        lines.append("Failed step: \(manager.failedStep?.title ?? "-")")
        lines.append("")
        lines.append("## Device")
        lines.append("\(device.systemName) \(device.systemVersion), \(machineIdentifier())")
        lines.append("")
        lines.append("## LiveContainer")
        lines.append("Status: \(environment.status.title)")
        lines.append("LC_HOME_PATH: \(environment.lcHomePath ?? "<unset>")")
        lines.append("LP_HOME_PATH: \(environment.lpHomePath ?? "<unset>")")
        lines.append("LCSharedUtils class: \(environment.hasLCRuntime ? "present" : "absent")")
        lines.append("isLiveProcess: \(environment.isLiveProcessFlag), isSharedApp: \(environment.isSharedAppFlag)")
        lines.append("Host scheme: \(environment.hostScheme)")
        lines.append("App group path: \(environment.appGroupPath ?? "<nil>")")
        lines.append("Applications folder: \(environment.applicationsFolder.path)")
        lines.append("Location: \(environment.location.rawValue), writable: \(environment.isApplicationsFolderWritable)")
        lines.append("Folder name (bundle-name): \(environment.bundleFolderName)")
        if let lcInfo {
            lines.append("LCAppInfo.plist: \(lcInfo.count) keys")
            for key in ["LCPatchRevision", "doUseLCBundleId", "LCOrignalBundleIdentifier", "LCDataUUID", "isJITNeeded", "dontSign", "MultitaskSpecified"] {
                if let value = lcInfo[key] {
                    lines.append("  \(key) = \(value)")
                }
            }
        } else {
            lines.append("LCAppInfo.plist: not found")
        }
        lines.append("")
        lines.append("## Environment flags")
        let environmentVariables = ProcessInfo.processInfo.environment
        let interesting = environmentVariables.keys
            .filter { $0.hasPrefix("LC_") || $0.hasPrefix("LP_") || ["HOME", "CFFIXED_USER_HOME", "TMPDIR"].contains($0) }
            .sorted()
        for key in interesting {
            lines.append("\(key)=\(environmentVariables[key] ?? "")")
        }
        lines.append("")
        lines.append("## Manifest")
        lines.append(manager.manifestJSON ?? "<none fetched>")
        lines.append("")
        lines.append("## Update log")
        lines.append(manager.log.text)
        return lines.joined(separator: "\n")
    }

    private static func describe(_ status: UpdateCheckStatus) -> String {
        switch status {
        case .idle: return "idle"
        case .checking: return "checking"
        case .upToDate: return "up to date"
        case .available: return "update available"
        case .failed(let error): return "failed: \(error.title)"
        }
    }

    private static func describe(_ state: UpdateInstallState) -> String {
        switch state {
        case .idle: return "idle"
        case .running: return "running"
        case .installed: return "installed, waiting for relaunch"
        case .failed(let error): return "failed: \(error.title) – \(error.message)"
        }
    }

    private static func machineIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}
