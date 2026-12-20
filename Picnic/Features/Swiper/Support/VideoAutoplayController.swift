import AVFoundation
import Combine
import Foundation
import Observation
import Photos

/// Plays the swiper's top-card video inline. One shared `AVPlayer` loops the current video
/// (muted), and only one video plays at a time. The swiper tells it which card is on top with
/// `update(current:upcoming:)` and pauses it with `suspend(_:)` / `resume(_:)`.
@MainActor
@Observable
final class VideoAutoplayController {
    /// Reasons playback is held, on top of the user's own pause.
    enum Suspension: Hashable {
        case background, fullScreen, hidden
    }

    /// The shared player. Hand it out only through `player(for:)`.
    let player: AVPlayer

    /// The asset whose video is loaded in `player`.
    private(set) var activeID: String?
    /// Set once the active video's first frame is on screen (the poster can hide).
    private(set) var readyID: String?
    /// iCloud download progress (0...1) by asset ID, only while a download runs.
    private(set) var downloadProgress: [String: Double] = [:]
    /// The user paused the current video (reset for every new card).
    private(set) var isUserPaused = false
    private(set) var isMuted = true
    /// Playback position of the active video, 0...1.
    private(set) var playbackProgress: Double = 0
    /// The Settings choice. `.off` releases everything.
    private(set) var mode: VideoAutoplayMode = .on

    /// The current video plus the next two are kept ready.
    static let cacheLimit = 3

    /// The shared image manager (also used for Live Photo motion on the top card).
    @ObservationIgnored private(set) var manager: PHImageManager?
    @ObservationIgnored private var items: [String: AVPlayerItem] = [:]
    @ObservationIgnored private var loads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var suspensions: Set<Suspension> = []
    @ObservationIgnored private var pendingStart: (id: String, time: CMTime)?
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var audioCategory: AVAudioSession.Category?
    @ObservationIgnored private var timeObserver: Any?

    init() {
        let player = AVPlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        self.player = player

        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.tick(time)
            }
        }

        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
                self.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                self.updatePlayback()
            }
            .store(in: &cancellables)
    }

    /// Call once with the shared image manager before the first `update`.
    func configure(manager: PHImageManager) {
        self.manager = manager
    }

    func setMode(_ newMode: VideoAutoplayMode) {
        guard newMode != mode else { return }
        mode = newMode
        if newMode == .off {
            release()
        }
    }

    /// iCloud downloads are allowed with `.on`, and with `.wifiOnly` unless the network is cellular or constrained.
    var allowsNetworkAccess: Bool {
        switch mode {
        case .on: return true
        case .wifiOnly: return !NetworkMonitor.shared.isExpensive
        case .off: return false
        }
    }

    // MARK: Queries

    /// The shared player, but only for the card that owns it.
    func player(for assetID: String) -> AVPlayer? {
        activeID == assetID ? player : nil
    }

    /// True once the asset's video frames are showing (hide the poster).
    func isShowingVideo(for assetID: String) -> Bool {
        readyID == assetID && activeID == assetID
    }

    /// Playback position (0...1) of the asset's video, or 0 when it isn't the active one.
    func progress(for assetID: String) -> Double {
        activeID == assetID ? playbackProgress : 0
    }

    /// The active video's position, for continuing in the full-screen viewer.
    func currentTime(for assetID: String) -> CMTime? {
        guard activeID == assetID, player.currentItem != nil else { return nil }
        let time = player.currentTime()
        return time.isValid && time.isNumeric ? time : nil
    }

    // MARK: Deck updates

    /// Makes `current` the playing card (if it is a video) and prefetches the next videos in `upcoming`.
    /// Items and requests outside that window (at most `cacheLimit`) are dropped or cancelled.
    func update(current: PHAsset?, upcoming: [PHAsset]) {
        guard mode != .off else {
            release()
            return
        }
        var wanted: [PHAsset] = []
        if let current, current.isVideo {
            wanted.append(current)
        }
        for asset in upcoming where asset.isVideo && wanted.count < Self.cacheLimit {
            wanted.append(asset)
        }
        let wantedIDs = Set(wanted.map(\.localIdentifier))

        for (id, task) in loads where !wantedIDs.contains(id) {
            task.cancel()
            loads[id] = nil
            downloadProgress[id] = nil
        }
        for id in Array(items.keys) where !wantedIDs.contains(id) {
            items[id] = nil
        }

        activate(current?.isVideo == true ? current : nil)
        for asset in wanted {
            load(asset)
        }
    }

    /// Called by the card's player layer.
    func setReadyForDisplay(_ ready: Bool, for assetID: String) {
        guard activeID == assetID else { return }
        if ready {
            if readyID != assetID { readyID = assetID }
        } else if readyID == assetID, player.currentItem == nil {
            readyID = nil
        }
    }

    /// Where the active video should start when it is (re)attached, e.g. after the full-screen viewer.
    func continueFrom(_ time: CMTime, for assetID: String) {
        guard time.isValid, time.isNumeric else { return }
        if activeID == assetID, player.currentItem != nil {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            pendingStart = (assetID, time)
        }
    }

    // MARK: Playback control

    /// Pauses or resumes the current video for the user.
    func togglePause() {
        guard activeID != nil else { return }
        isUserPaused.toggle()
        updatePlayback()
    }

    /// Mutes or unmutes playback and switches the audio session to match.
    func setMuted(_ muted: Bool) {
        guard muted != isMuted else { return }
        isMuted = muted
        player.isMuted = muted
        if muted, audioCategory == .playback {
            // Pause briefly so deactivating the session lets other apps' audio resume.
            player.pause()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        updatePlayback()
    }

    func suspend(_ reason: Suspension) {
        suspensions.insert(reason)
        updatePlayback()
    }

    func resume(_ reason: Suspension) {
        suspensions.remove(reason)
        updatePlayback()
    }

    /// Stops playback, drops every item and request, and hands the audio session back.
    func release() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        for task in loads.values { task.cancel() }
        loads.removeAll()
        items.removeAll()
        downloadProgress.removeAll()
        activeID = nil
        readyID = nil
        isUserPaused = false
        playbackProgress = 0
        restoreAudioSession()
    }

    // MARK: Private

    private func activate(_ asset: PHAsset?) {
        let id = asset?.localIdentifier
        guard id != activeID else {
            updatePlayback()
            return
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        activeID = id
        readyID = nil
        isUserPaused = false
        playbackProgress = 0
        if let id, let item = items[id] {
            attach(item, id: id)
        }
        updatePlayback()
    }

    private func attach(_ item: AVPlayerItem, id: String) {
        player.replaceCurrentItem(with: item)
        var start = CMTime.zero
        if let pendingStart, pendingStart.id == id {
            start = pendingStart.time
        }
        pendingStart = nil
        if CMTimeCompare(item.currentTime(), start) != 0 {
            player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func updatePlayback() {
        let shouldPlay = activeID != nil && player.currentItem != nil && !isUserPaused && suspensions.isEmpty
        if shouldPlay {
            applyAudioSession()
            player.play()
        } else {
            player.pause()
        }
    }

    private func load(_ asset: PHAsset) {
        let id = asset.localIdentifier
        guard items[id] == nil, loads[id] == nil, let manager else { return }
        let allowsNetwork = allowsNetworkAccess
        let onProgress: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in
                self?.reportDownload(fraction, for: id)
            }
        }
        loads[id] = Task { [weak self] in
            let item = await VideoAutoplayController.requestPlayerItem(
                for: asset,
                manager: manager,
                allowsNetwork: allowsNetwork,
                onProgress: onProgress
            )
            guard !Task.isCancelled, let self else { return }
            self.loads[id] = nil
            self.downloadProgress[id] = nil
            guard let item else { return }
            self.items[id] = item
            if self.activeID == id, self.player.currentItem == nil {
                self.attach(item, id: id)
                self.updatePlayback()
            }
        }
    }

    private func tick(_ time: CMTime) {
        guard let item = player.currentItem else { return }
        let duration = item.duration
        guard duration.isValid, duration.isNumeric, time.isValid, time.isNumeric else { return }
        let total = CMTimeGetSeconds(duration)
        guard total > 0 else { return }
        let value = max(0, min(1, CMTimeGetSeconds(time) / total))
        if abs(value - playbackProgress) > 0.001 {
            playbackProgress = value
        }
    }

    private func reportDownload(_ fraction: Double, for id: String) {
        // Late callbacks after the item arrived or the request was cancelled are ignored.
        guard loads[id] != nil else { return }
        downloadProgress[id] = max(0, min(1, fraction))
    }

    // MARK: Audio session

    /// Muted playback uses `.ambient`, so the user's music keeps playing. With sound on it uses `.playback`.
    private func applyAudioSession() {
        let category: AVAudioSession.Category = isMuted ? .ambient : .playback
        guard audioCategory != category else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(category, mode: isMuted ? .default : .moviePlayback)
            if !isMuted {
                try session.setActive(true)
            }
            audioCategory = category
        } catch {
            print("VideoAutoplayController: audio session error: \(error)")
        }
    }

    private func restoreAudioSession() {
        guard audioCategory != nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.soloAmbient, mode: .default)
        audioCategory = nil
    }

    // MARK: PhotoKit

    /// Requests a player item, cancelling the PhotoKit request when the calling task is cancelled.
    nonisolated private static func requestPlayerItem(
        for asset: PHAsset,
        manager: PHImageManager,
        allowsNetwork: Bool,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async -> AVPlayerItem? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = allowsNetwork
        options.deliveryMode = .automatic
        options.version = .current
        options.progressHandler = { progress, _, _, _ in
            onProgress(progress)
        }

        let request = PlayerItemRequest()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<AVPlayerItem?, Never>) in
                guard request.begin(continuation) else { return }
                let requestID = manager.requestPlayerItem(forVideo: asset, options: options) { item, _ in
                    request.finish(item)
                }
                if !request.setRequestID(requestID) {
                    manager.cancelImageRequest(requestID)
                }
            }
        } onCancel: {
            if let requestID = request.cancel() {
                manager.cancelImageRequest(requestID)
            }
        }
    }
}

/// Thread-safe state for one PhotoKit player-item request: resumes its continuation exactly once,
/// whether PhotoKit answers or the task is cancelled first.
private final class PlayerItemRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<AVPlayerItem?, Never>?
    private var requestID: PHImageRequestID?
    private var isCancelled = false

    /// Stores the continuation. Returns false (and resumes with nil) if already cancelled.
    func begin(_ continuation: CheckedContinuation<AVPlayerItem?, Never>) -> Bool {
        lock.lock()
        if isCancelled {
            lock.unlock()
            continuation.resume(returning: nil)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    /// Stores the request ID. Returns false if the task was cancelled meanwhile (cancel the request).
    func setRequestID(_ id: PHImageRequestID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        requestID = id
        return !isCancelled
    }

    func finish(_ item: AVPlayerItem?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: item)
    }

    /// Marks the request cancelled, resumes with nil, and returns the request ID to cancel.
    func cancel() -> PHImageRequestID? {
        lock.lock()
        isCancelled = true
        let id = requestID
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: nil)
        return id
    }
}
