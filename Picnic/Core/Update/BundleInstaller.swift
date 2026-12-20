import Foundation

/// Validates an unpacked Picnic.app and swaps it in for the running bundle, following the recommended
/// algorithm in livecontainer-notes.md: carry `LCAppInfo.plist` over with `LCPatchRevision = -1` (so
/// LiveContainer re-patches and re-signs on the next launch from its list), keep the exact folder name,
/// then two renames with rollback.
enum BundleInstaller {
    struct ValidatedApp {
        let url: URL
        let executable: String
        let version: String
        let build: String
    }

    // MARK: Validate

    static func validate(newApp: URL, manifest: UpdateManifest, environment: LiveContainerEnvironment, log: UpdateLog) throws -> ValidatedApp {
        let fileManager = FileManager.default
        let infoURL = newApp.appendingPathComponent("Info.plist")
        guard let info = readPlist(infoURL) else {
            throw UpdateError.invalidBundle("\(newApp.lastPathComponent) has no readable Info.plist.")
        }

        let expectedID = UpdateConfig.bundleID
        let newID = info["CFBundleIdentifier"] as? String ?? "<missing>"
        log.add("New bundle: \(newApp.lastPathComponent), CFBundleIdentifier \(newID)")
        guard newID == expectedID else {
            throw UpdateError.bundleIDMismatch(expected: expectedID, found: newID)
        }
        if let manifestID = manifest.bundleID, manifestID != expectedID {
            throw UpdateError.bundleIDMismatch(expected: expectedID, found: "\(manifestID) (in version.json)")
        }

        // The running app must be Picnic too. With LiveContainer's "Use LiveContainer's bundle ID" option the
        // running ID is LiveContainer's, and Picnic's own ID is kept in LCAppInfo.plist.
        let lcInfo = environment.readLCAppInfo()
        if environment.usesLCBundleID(lcInfo) {
            let original = environment.originalBundleID(lcInfo)
            log.add("doUseLCBundleId is on (running as \(environment.runningBundleID ?? "?"), original \(original ?? "unknown"))")
            if let original, original != expectedID {
                throw UpdateError.bundleIDMismatch(expected: expectedID, found: "\(original) (running app)")
            }
        } else if let running = environment.runningBundleID, running != expectedID {
            throw UpdateError.bundleIDMismatch(expected: expectedID, found: "\(running) (running app)")
        }

        guard let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty, !executable.contains("/") else {
            throw UpdateError.invalidBundle("CFBundleExecutable is missing.")
        }
        let executableURL = newApp.appendingPathComponent(executable)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: executableURL.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw UpdateError.invalidBundle("The executable \"\(executable)\" is missing from the bundle.")
        }
        do {
            try fileManager.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: executableURL.path)
        } catch {
            throw UpdateError.permissions("Couldn't mark \(executable) executable: \(error.localizedDescription)")
        }

        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        guard version == manifest.version, build == String(manifest.build) else {
            throw UpdateError.versionMismatch(expected: "\(manifest.version) (\(manifest.build))", found: "\(version) (\(build))")
        }
        log.add("Validated \(executable), version \(version) (\(build))")
        return ValidatedApp(url: newApp, executable: executable, version: version, build: build)
    }

    // MARK: Locate

    /// Re-checks the running bundle right before touching it.
    static func locateCurrentBundle(environment: LiveContainerEnvironment, log: UpdateLog) throws -> URL {
        try environment.requireSelfUpdatable()
        let fileManager = FileManager.default
        let current = environment.bundleURL
        log.add("Installed bundle: \(current.path)")
        log.add("Applications folder: \(environment.applicationsFolder.path) [\(environment.location.rawValue)]")
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: current.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw UpdateError.unexpectedLocation("\(current.path) doesn't exist.")
        }
        guard fileManager.fileExists(atPath: environment.lcAppInfoURL.path) else {
            throw UpdateError.invalidBundle("The installed bundle has no LCAppInfo.plist, so LiveContainer's settings for Picnic can't be carried over.")
        }
        guard environment.isApplicationsFolderWritable else {
            throw UpdateError.permissions("\(environment.applicationsFolder.path) isn't writable.")
        }
        return current
    }

    // MARK: Prepare

    /// Copies LiveContainer's record into the new bundle, forcing a re-patch and re-sign.
    static func prepare(newApp: URL, current: URL, environment: LiveContainerEnvironment, log: UpdateLog) throws {
        let fileManager = FileManager.default
        guard var lcInfo = environment.readLCAppInfo() else {
            throw UpdateError.invalidBundle("LCAppInfo.plist in the installed bundle couldn't be read.")
        }
        let oldRevision = lcInfo["LCPatchRevision"].map { "\($0)" } ?? "none"
        lcInfo["LCPatchRevision"] = -1
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: lcInfo, format: .binary, options: 0)
            try data.write(to: newApp.appendingPathComponent("LCAppInfo.plist"), options: .atomic)
        } catch {
            throw UpdateError.permissions("Couldn't write LCAppInfo.plist into the new bundle: \(error.localizedDescription)")
        }
        log.add("Copied LCAppInfo.plist (\(lcInfo.count) keys), LCPatchRevision \(oldRevision) → -1")

        let infoURL = newApp.appendingPathComponent("Info.plist")
        if var newInfo = readPlist(infoURL) {
            var changed = false
            if environment.usesLCBundleID(lcInfo),
               let hostID = readPlist(current.appendingPathComponent("Info.plist"))?["CFBundleIdentifier"] as? String {
                newInfo["CFBundleIdentifier"] = hostID
                changed = true
                log.add("Kept LiveContainer's bundle ID \(hostID) in the new Info.plist")
            }
            for key in ["LCBundleIdentifier", "LCBundleExecutable"] where newInfo[key] != nil {
                newInfo.removeValue(forKey: key)
                changed = true
            }
            if changed {
                do {
                    let data = try PropertyListSerialization.data(fromPropertyList: newInfo, format: .binary, options: 0)
                    try data.write(to: infoURL, options: .atomic)
                } catch {
                    throw UpdateError.permissions("Couldn't update the new Info.plist: \(error.localizedDescription)")
                }
            }
        }
        for icon in ["LCAppIconLight.png", "LCAppIconDark.png"] {
            try? fileManager.removeItem(at: newApp.appendingPathComponent(icon))
        }
    }

    // MARK: Swap

    /// current → backup, then new → current. Rolls back if the second rename fails.
    static func swap(newApp: URL, current: URL, backup: URL, log: UpdateLog) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: backup.path) {
            do {
                try fileManager.removeItem(at: backup)
            } catch {
                throw UpdateError.swapFailed("An old backup at \(backup.lastPathComponent) couldn't be removed: \(error.localizedDescription)", rolledBack: true)
            }
        }

        do {
            try fileManager.moveItem(at: current, to: backup)
            log.add("Renamed \(current.lastPathComponent) → \(backup.lastPathComponent)")
        } catch {
            throw UpdateError.swapFailed("Moving the current app aside failed: \(error.localizedDescription)", rolledBack: true)
        }

        do {
            try fileManager.moveItem(at: newApp, to: current)
            log.add("Renamed new \(newApp.lastPathComponent) → \(current.lastPathComponent)")
        } catch {
            let reason = error.localizedDescription
            log.error("Moving the new app in failed: \(reason). Rolling back.")
            if fileManager.fileExists(atPath: current.path) {
                try? fileManager.removeItem(at: current)
            }
            do {
                try fileManager.moveItem(at: backup, to: current)
                log.add("Rolled back: restored \(current.lastPathComponent)")
                throw UpdateError.swapFailed(reason, rolledBack: true)
            } catch let updateError as UpdateError {
                throw updateError
            } catch {
                log.error("Rollback failed: \(error.localizedDescription). The previous app is at \(backup.path)")
                throw UpdateError.swapFailed("\(reason); rollback failed: \(error.localizedDescription)", rolledBack: false)
            }
        }

        // Sanity check the result.
        let installed = readPlist(current.appendingPathComponent("Info.plist"))
        let version = installed?["CFBundleShortVersionString"] as? String ?? "?"
        let build = installed?["CFBundleVersion"] as? String ?? "?"
        log.add("Installed bundle now reports \(version) (\(build))")
    }

    // MARK: Cleanup

    /// Best effort: removes the backup and staging folders left by the previous update, plus old temp folders.
    static func cleanupLeftovers(environment: LiveContainerEnvironment, log: UpdateLog) {
        let fileManager = FileManager.default
        if environment.lcHomePath != nil, environment.location != .unknown {
            for folder in [environment.backupFolder, environment.stagingFolder] where fileManager.fileExists(atPath: folder.path) {
                do {
                    try fileManager.removeItem(at: folder)
                    log.add("Cleanup: removed \(folder.lastPathComponent)")
                } catch {
                    log.warn("Cleanup: couldn't remove \(folder.lastPathComponent): \(error.localizedDescription)")
                }
            }
        }
        let temp = fileManager.temporaryDirectory
        if let items = try? fileManager.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix(workFolderPrefix) {
                try? fileManager.removeItem(at: item)
            }
        }
    }

    static let workFolderPrefix = "PicnicUpdate-"

    static func makeWorkFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(workFolderPrefix)\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw UpdateError.permissions("Couldn't create a temporary folder: \(error.localizedDescription)")
        }
        return folder
    }

    static func makeStagingFolder(_ staging: URL, log: UpdateLog) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: staging.path) {
            try? fileManager.removeItem(at: staging)
        }
        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            throw UpdateError.permissions("Couldn't create \(staging.lastPathComponent) in LiveContainer's Applications folder: \(error.localizedDescription)")
        }
        log.add("Staging folder: \(staging.path)")
    }

    static func readPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }
}
