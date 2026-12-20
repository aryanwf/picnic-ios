import Foundation
import Observation
import UIKit

enum UpdateCheckStatus: Equatable {
    case idle
    case checking
    case upToDate
    case available
    case failed(UpdateError)
}

enum UpdateInstallState: Equatable {
    case idle
    case running
    case installed
    case failed(UpdateError)

    var isRunning: Bool { self == .running }
}

/// Owns the update state: checks GitHub, runs the download → verify → unpack → validate → swap pipeline,
/// and exposes everything the banner, sheet and Settings section show. UI state lives on the main actor;
/// network and file work runs off it.
@MainActor
@Observable
final class UpdateManager {
    static let shared = UpdateManager()

    let log = UpdateLog.shared

    private(set) var checkStatus: UpdateCheckStatus = .idle
    private(set) var installState: UpdateInstallState = .idle
    private(set) var manifest: UpdateManifest?
    private(set) var manifestJSON: String?
    private(set) var lastCheck: Date?
    private(set) var hasToken: Bool
    private(set) var maskedToken: String?
    private(set) var autoCheckEnabled: Bool
    private(set) var environment: LiveContainerEnvironment

    private(set) var currentStep: UpdateStep?
    private(set) var completedSteps: Set<UpdateStep> = []
    private(set) var failedStep: UpdateStep?
    private(set) var stepProgress: Double?
    private(set) var stepDetail: String?

    private(set) var toastMessage: String?
    private(set) var dismissedBannerKey: String?
    /// Release notes of the build that's running, when known (after an in-app update or a check that found it).
    private(set) var runningNotes: RunningNotes?
    var isSheetPresented = false
    /// "What's new" for the running build, opened from the "Updated to X" toast.
    var isWhatsNewPresented = false

    @ObservationIgnored private var ipaAssetURL: URL?
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var didLaunch = false

    private init() {
        let defaults = UserDefaults.standard
        let token = GitHubTokenStore.load()
        hasToken = token != nil
        maskedToken = token.map(GitHubTokenStore.masked)
        autoCheckEnabled = defaults.object(forKey: UpdateConfig.Key.autoCheck) as? Bool ?? true
        lastCheck = defaults.object(forKey: UpdateConfig.Key.lastCheck) as? Date
        dismissedBannerKey = defaults.string(forKey: UpdateConfig.Key.dismissedBanner)
        runningNotes = RunningNotes.load()
        environment = LiveContainerEnvironment.current()
    }

    // MARK: Derived state

    var isUpdateAvailable: Bool { checkStatus == .available && manifest != nil }

    var shouldShowBanner: Bool {
        guard isUpdateAvailable, let manifest, installState == .idle, !isSheetPresented else { return false }
        return dismissedBannerKey != manifest.identity
    }

    var isChecking: Bool { checkStatus == .checking }

    var canCancel: Bool {
        guard installState.isRunning, let currentStep else { return false }
        return currentStep < .install
    }

    var lastCheckText: String {
        guard let lastCheck else { return "Never" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: lastCheck, relativeTo: Date())
    }

    var statusText: String {
        switch checkStatus {
        case .idle: return "Not checked yet"
        case .checking: return "Checking…"
        case .upToDate: return "Picnic is up to date"
        case .available: return "Picnic \(manifest?.displayVersion ?? "") is available"
        case .failed(let error): return error.title
        }
    }

    // MARK: Launch and checks

    /// Runs once per process: cleans up after a previous update, shows the "Updated" toast, restores the cached
    /// manifest and runs the throttled automatic check.
    func onLaunch() async {
        guard !didLaunch else { return }
        didLaunch = true
        let env = LiveContainerEnvironment.current()
        environment = env
        let updateLog = log
        updateLog.add("Launch: Picnic \(LocalVersion.display), \(env.summary)")
        await Task.detached(priority: .utility) {
            BundleInstaller.cleanupLeftovers(environment: env, log: updateLog)
        }.value
        showPendingToastIfNeeded()
        restoreCachedManifest()
        await autoCheckIfDue()
    }

    /// Checks when automatic checks are on and the last check is older than the interval. No token needed.
    func autoCheckIfDue() async {
        guard didLaunch, autoCheckEnabled, !installState.isRunning, !isChecking else { return }
        let now = Date()
        if let lastCheck, now >= lastCheck, now.timeIntervalSince(lastCheck) < UpdateConfig.autoCheckInterval {
            return
        }
        await checkForUpdates(userInitiated: false)
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !isChecking else { return }
        let client = makeClient()
        checkStatus = .checking
        log.add("\(userInitiated ? "Checking for updates (manual)" : "Checking for updates (automatic)") \(client.hasToken ? "via the GitHub API with the saved token" : "anonymously from the public release")")
        do {
            let latest = try await client.fetchLatest()
            recordCheck()
            apply(latest)
            if userInitiated {
                Haptics.notify(checkStatus == .available ? .success : .warning)
            }
        } catch {
            let updateError = UpdateError.wrap(error)
            log.error("Check failed: \(updateError.message)")
            checkStatus = .failed(updateError)
            if userInitiated { Haptics.error() }
        }
    }

    /// A client with the saved token if there is one, otherwise an anonymous one. Refreshes the token state.
    private func makeClient() -> GitHubClient {
        let token = GitHubTokenStore.load()
        hasToken = token != nil
        maskedToken = token.map(GitHubTokenStore.masked)
        return GitHubClient(token: token)
    }

    private func apply(_ latest: GitHubClient.LatestRelease) {
        if let tokenError = latest.tokenError {
            log.warn("GitHub rejected the saved token (\(tokenError.title)); used the public release link instead")
        }
        manifest = latest.manifest
        manifestJSON = latest.manifestJSON
        ipaAssetURL = latest.ipaAssetURL
        UserDefaults.standard.set(latest.manifestData, forKey: UpdateConfig.Key.cachedManifest)
        rememberNotesIfRunning(latest.manifest)
        let newer = latest.manifest.isNewerThanRunningApp
        checkStatus = newer ? .available : .upToDate
        log.add("Remote \(latest.manifest.displayVersion) [\(latest.manifest.shortCommit ?? "?")], local \(LocalVersion.display): \(newer ? "update available" : "up to date")")
    }

    private func recordCheck() {
        let now = Date()
        lastCheck = now
        UserDefaults.standard.set(now, forKey: UpdateConfig.Key.lastCheck)
    }

    private func restoreCachedManifest() {
        guard manifest == nil,
              let data = UserDefaults.standard.data(forKey: UpdateConfig.Key.cachedManifest),
              let cached = try? JSONDecoder().decode(UpdateManifest.self, from: data) else { return }
        manifest = cached
        manifestJSON = String(data: data, encoding: .utf8)
        rememberNotesIfRunning(cached)
        if cached.isNewerThanRunningApp {
            checkStatus = .available
            log.add("Cached manifest: \(cached.displayVersion) is still newer than \(LocalVersion.display)")
        }
    }

    // MARK: Settings

    func setAutoCheck(_ enabled: Bool) {
        autoCheckEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: UpdateConfig.Key.autoCheck)
    }

    /// Saves the token to the Keychain. Returns an error message, or nil on success.
    func saveToken(_ token: String) -> String? {
        if let error = GitHubTokenStore.save(token) {
            log.error(error)
            return error
        }
        let saved = GitHubTokenStore.load()
        hasToken = saved != nil
        maskedToken = saved.map(GitHubTokenStore.masked)
        if checkStatus.isAuthFailure {
            checkStatus = .idle
        }
        log.add("GitHub token saved to the Keychain (\(maskedToken ?? "?"))")
        return nil
    }

    func clearToken() {
        GitHubTokenStore.clear()
        hasToken = false
        maskedToken = nil
        if checkStatus.isAuthFailure {
            checkStatus = .idle
        }
        log.add("GitHub token removed; updates use the public release")
    }

    /// Tests the saved token against the API, without the anonymous fallback. Returns (success, message).
    func testConnection() async -> (Bool, String) {
        guard let token = GitHubTokenStore.load() else { return (false, "No token saved. Updates work without one.") }
        log.add("Testing the GitHub token")
        do {
            let latest = try await GitHubClient(token: token).fetchLatest(allowAnonymousFallback: false)
            recordCheck()
            apply(latest)
            return (true, "Token works with \(UpdateConfig.repoSlug). Latest build: \(latest.manifest.displayVersion).")
        } catch {
            let updateError = UpdateError.wrap(error)
            log.error("Connection test failed: \(updateError.message)")
            return (false, updateError.message)
        }
    }

    // MARK: Banner, sheet, toast

    func presentSheet() {
        isSheetPresented = true
    }

    func dismissBanner() {
        guard let manifest else { return }
        dismissedBannerKey = manifest.identity
        UserDefaults.standard.set(manifest.identity, forKey: UpdateConfig.Key.dismissedBanner)
    }

    /// Called when the update sheet goes away: forget a finished failure so the next attempt starts clean.
    func sheetDidDismiss() {
        if case .failed = installState {
            installState = .idle
            currentStep = nil
            failedStep = nil
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        Haptics.success()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.runningNotes?.hasNotes == true ? 7 : 4))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        toastMessage = nil
    }

    /// Tapping the "Updated to X" toast: show the running build's notes if there are any.
    func toastTapped() {
        dismissToast()
        if runningNotes?.hasNotes == true {
            isWhatsNewPresented = true
        }
    }

    private func rememberNotesIfRunning(_ manifest: UpdateManifest) {
        guard manifest.version == LocalVersion.version, manifest.build == LocalVersion.buildNumber else { return }
        let notes = RunningNotes(version: manifest.version, build: manifest.build, display: manifest.displayVersion, notes: manifest.notes ?? "")
        guard notes != runningNotes else { return }
        runningNotes = notes
        notes.save()
    }

    private func showPendingToastIfNeeded() {
        let defaults = UserDefaults.standard
        guard let pending = defaults.dictionary(forKey: UpdateConfig.Key.pendingToast) else { return }
        defaults.removeObject(forKey: UpdateConfig.Key.pendingToast)
        let version = pending["version"] as? String ?? ""
        let build = pending["build"] as? Int ?? -1
        let display = pending["display"] as? String ?? "\(version) (\(build))"
        if version == LocalVersion.version, build == LocalVersion.buildNumber {
            log.add("Update finished: now running \(LocalVersion.display)")
            if let notes = pending["notes"] as? String {
                let running = RunningNotes(version: version, build: build, display: display, notes: notes)
                runningNotes = running
                running.save()
            }
            showToast("Updated to \(display)")
        } else {
            log.warn("Expected \(display) after the update, but running \(LocalVersion.display)")
        }
    }

    // MARK: Update pipeline

    func startUpdate() {
        guard !installState.isRunning else { return }
        installTask = Task { [weak self] in
            await self?.runPipeline()
        }
    }

    func retry() {
        installState = .idle
        startUpdate()
    }

    func cancelUpdate() {
        guard canCancel else { return }
        log.warn("Cancel requested")
        installTask?.cancel()
    }

    private func runPipeline() async {
        installState = .running
        completedSteps = []
        failedStep = nil
        currentStep = nil
        log.add("━━ Update started from \(LocalVersion.display) ━━")

        var workFolder: URL?
        var stagingFolder: URL?
        var keepStaging = false
        let updateLog = log

        do {
            // Preflight: refuse early (before downloading anything) where an in-place update can't work.
            begin(.preflight)
            let environment = LiveContainerEnvironment.current()
            self.environment = environment
            log.add("Environment: \(environment.summary)")
            log.add("LC_HOME_PATH=\(environment.lcHomePath ?? "<unset>"), LP_HOME_PATH=\(environment.lpHomePath ?? "<unset>"), LCSharedUtils=\(environment.hasLCRuntime ? "yes" : "no"), scheme=\(environment.hostScheme)")
            try environment.requireSelfUpdatable()
            let client = makeClient()
            log.add("Refreshing the release manifest \(client.hasToken ? "via the GitHub API" : "from the public release")")
            let latest = try await client.fetchLatest()
            recordCheck()
            apply(latest)
            let manifest = latest.manifest
            guard manifest.isValidChecksum else { throw UpdateError.manifestInvalid("sha256 \"\(manifest.sha256)\" isn't a SHA-256 digest") }
            guard manifest.size > 0 else { throw UpdateError.manifestInvalid("size is \(manifest.size)") }
            if !manifest.isNewerThanRunningApp {
                log.warn("\(manifest.displayVersion) isn't newer than \(LocalVersion.display); reinstalling it anyway")
            }
            finish(.preflight)

            // Download
            begin(.download)
            let work = try BundleInstaller.makeWorkFolder()
            workFolder = work
            let ipa = work.appendingPathComponent(UpdateConfig.ipaAssetName)
            log.add("Downloading \(manifest.sizeText) from \(latest.ipaAssetURL.absoluteString)")
            let expectedSize = manifest.size
            let throttle = ProgressThrottle { [weak self] value in
                Task { @MainActor [weak self] in
                    self?.stepProgress = value
                }
            }
            let detailSink: @Sendable (Int64, Int64) -> Void = { [weak self] written, expected in
                let total = expected > 0 ? expected : expectedSize
                throttle.report(total > 0 ? Double(written) / Double(total) : 0)
                let text = "\(ByteCountFormatter.string(fromByteCount: written, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
                Task { @MainActor [weak self] in
                    self?.stepDetail = text
                }
            }
            _ = try await client.downloadAsset(at: latest.ipaAssetURL, to: ipa, progress: detailSink)
            try Task.checkCancellation()
            finish(.download)

            // Verify size and SHA-256
            begin(.verify)
            let verifyThrottle = makeThrottle()
            let digest = try await Task.detached(priority: .userInitiated) {
                try FileHasher.sizeAndSHA256(of: ipa) { verifyThrottle.report($0) }
            }.value
            log.add("Size \(digest.size) bytes (expected \(manifest.size))")
            guard digest.size == manifest.size else {
                throw UpdateError.sizeMismatch(expected: manifest.size, actual: digest.size)
            }
            log.add("SHA-256 \(digest.sha256)")
            guard digest.sha256 == manifest.sha256 else {
                throw UpdateError.hashMismatch(expected: manifest.sha256, actual: digest.sha256)
            }
            try Task.checkCancellation()
            finish(.verify)

            // Unpack into a staging folder next to the installed bundle (same volume, name not ending in .app).
            begin(.extract)
            let staging = environment.stagingFolder
            try await Task.detached(priority: .userInitiated) {
                try BundleInstaller.makeStagingFolder(staging, log: updateLog)
            }.value
            stagingFolder = staging
            let extractThrottle = makeThrottle()
            let newApp = try await Task.detached(priority: .userInitiated) {
                try IPAExtractor.extractApp(from: ipa, to: staging, log: updateLog) { extractThrottle.report($0) }
            }.value
            try Task.checkCancellation()
            finish(.extract)

            // Validate
            begin(.validate)
            _ = try await Task.detached(priority: .userInitiated) {
                try BundleInstaller.validate(newApp: newApp, manifest: manifest, environment: environment, log: updateLog)
            }.value
            try Task.checkCancellation()
            finish(.validate)

            // Locate the installed bundle
            begin(.locate)
            let current = try await Task.detached(priority: .userInitiated) {
                try BundleInstaller.locateCurrentBundle(environment: environment, log: updateLog)
            }.value
            try Task.checkCancellation()
            finish(.locate)

            // Swap (no cancelling from here on)
            begin(.install)
            keepStaging = true
            try await Task.detached(priority: .userInitiated) {
                try BundleInstaller.prepare(newApp: newApp, current: current, environment: environment, log: updateLog)
                try BundleInstaller.swap(newApp: newApp, current: current, backup: environment.backupFolder, log: updateLog)
            }.value
            keepStaging = false
            finish(.install)

            UserDefaults.standard.set(
                ["version": manifest.version, "build": manifest.build, "display": manifest.displayVersion, "notes": manifest.notes ?? ""],
                forKey: UpdateConfig.Key.pendingToast
            )
            await cleanup(work: workFolder, staging: stagingFolder)
            log.add("Update installed. The backup is removed on the next launch.")
            currentStep = .relaunch
            installState = .installed
            Haptics.success()
        } catch {
            let updateError = UpdateError.wrap(error)
            if case .swapFailed(_, let rolledBack) = updateError, !rolledBack {
                keepStaging = true
            } else if case .swapFailed = updateError {
                keepStaging = false
            }
            failedStep = currentStep
            log.error("Failed at \(currentStep?.title ?? "start"): \(updateError.message)")
            await cleanup(work: workFolder, staging: keepStaging ? nil : stagingFolder)
            installState = .failed(updateError)
            Haptics.error()
        }
        stepProgress = nil
        stepDetail = nil
    }

    private func begin(_ step: UpdateStep) {
        currentStep = step
        stepProgress = nil
        stepDetail = nil
        log.add("▶ \(step.title)")
    }

    private func finish(_ step: UpdateStep) {
        completedSteps.insert(step)
        stepProgress = nil
        stepDetail = nil
        log.add("✓ \(step.title)")
    }

    private func makeThrottle() -> ProgressThrottle {
        ProgressThrottle { [weak self] value in
            Task { @MainActor [weak self] in
                self?.stepProgress = value
            }
        }
    }

    private func cleanup(work: URL?, staging: URL?) async {
        let updateLog = log
        await Task.detached(priority: .utility) {
            let fileManager = FileManager.default
            for folder in [work, staging].compactMap({ $0 }) where fileManager.fileExists(atPath: folder.path) {
                do {
                    try fileManager.removeItem(at: folder)
                    updateLog.add("Removed \(folder.lastPathComponent)")
                } catch {
                    updateLog.warn("Couldn't remove \(folder.path): \(error.localizedDescription)")
                }
            }
        }.value
    }

    // MARK: Relaunch and fallbacks

    /// Quits Picnic and reopens LiveContainer's app list. LiveContainer re-patches and re-signs Picnic when the
    /// user taps it there.
    func relaunchIntoLiveContainer() {
        log.add("Relaunching into LiveContainer (\(environment.hostScheme)://livecontainer-launch?bundle-name=ui)")
        if LCRuntime.launchToLiveContainerUI(scheme: environment.hostScheme) {
            return
        }
        log.error("LCSharedUtils.launchToGuestAppWithURL is unavailable or refused")
        failedStep = .relaunch
        installState = .failed(.relaunchFailed)
        Haptics.error()
    }

    var browserIPAURLString: String {
        manifest?.browserIPAURLString ?? UpdateConfig.browserIPAURLString
    }

    func copyIPALink() {
        UIPasteboard.general.string = browserIPAURLString
        log.add("Copied IPA link")
    }

    func copyDiagnostics() {
        UIPasteboard.general.string = UpdateDiagnostics.report(manager: self)
        log.add("Copied diagnostics")
    }

    /// Opens `livecontainer://install?url=<ipaURL>` with the public IPA link, which LiveContainer can download
    /// directly. LiveContainer ignores this URL while a guest app runs in it, so the release page is offered too.
    func openInstallViaLiveContainer() {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = browserIPAURLString.addingPercentEncoding(withAllowedCharacters: allowed) ?? browserIPAURLString
        guard let url = URL(string: "livecontainer://install?url=\(encoded)") else { return }
        log.add("Opening \(url.absoluteString)")
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            if !success { self?.log.warn("Couldn't open the LiveContainer install link") }
        }
    }

    func openReleasePage() {
        guard let url = UpdateConfig.releasePageURL else { return }
        log.add("Opening the release page")
        UIApplication.shared.open(url)
    }

    /// Switches to LiveContainer: the launch-to-UI helper when running inside it, otherwise its URL scheme.
    func openLiveContainer() {
        if environment.hasLCRuntime, environment.status == .detected {
            log.add("Opening LiveContainer via LCSharedUtils")
            if LCRuntime.launchToLiveContainerUI(scheme: environment.hostScheme) { return }
        }
        guard let url = URL(string: "\(environment.hostScheme)://") else { return }
        log.add("Opening \(url.absoluteString)")
        UIApplication.shared.open(url, options: [:]) { [weak self] success in
            if !success { self?.log.warn("LiveContainer didn't open (is it installed?)") }
        }
    }
}

/// The release notes of the running build, kept in UserDefaults so Settings can show them later.
struct RunningNotes: Codable, Equatable {
    let version: String
    let build: Int
    let display: String
    let notes: String

    var hasNotes: Bool { !ReleaseNotes(markdown: notes).isEmpty }

    /// Only returns notes that belong to the running build.
    static func load() -> RunningNotes? {
        guard let data = UserDefaults.standard.data(forKey: UpdateConfig.Key.runningNotes),
              let notes = try? JSONDecoder().decode(RunningNotes.self, from: data),
              notes.version == LocalVersion.version, notes.build == LocalVersion.buildNumber else { return nil }
        return notes
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: UpdateConfig.Key.runningNotes)
    }
}

private extension UpdateCheckStatus {
    var isAuthFailure: Bool {
        if case .failed(let error) = self { return error.isAuthProblem }
        return false
    }
}
