import Foundation
import AVFoundation
import Combine
import MediaPlayer

public enum RepeatMode: String, CaseIterable {
    case off
    case one
    case all

    public var menuLabel: String {
        switch self {
        case .off: return "Repeat Off"
        case .one: return "Repeat One"
        case .all: return "Repeat All in List"
        }
    }
}

public final class AudioPlayerService: ObservableObject, @unchecked Sendable {
    private static let logPrefix = "[AudioPlayerService]"
    /// Used for “double-press previous” behavior and UI copy.
    public static let previousTrackSeekThresholdSeconds: TimeInterval = 3

    private var player: AVQueuePlayer
    /// Retained reference to the item we handed to the player.
    /// `AVQueuePlayer` nils out `currentItem` when the last item finishes,
    /// so we need our own reference to match `AVPlayerItemDidPlayToEndTime`.
    private var activePlayerItem: AVPlayerItem?
    private var timeObserverToken: Any?
    private var itemDebugCancellables = Set<AnyCancellable>()

    @Published public var currentTrack: Track?
    @Published public private(set) var currentSourceItemID: UUID?
    @Published public var queue: [Track] = []
    @Published var deferredQueue: [URLItem] = []
    @Published public private(set) var currentDisplayTitle: String?
    @Published public var isPlaying: Bool = false
    @Published public var progress: Double = 0.0 // 0.0 to 1.0
    @Published public var duration: Double = 0.0
    @Published public var repeatMode: RepeatMode = .off
    @Published public private(set) var canGoToPreviousTrack: Bool = false
    @Published public private(set) var canGoToNextTrack: Bool = false

    private struct PlaybackSnapshot {
        let track: Track
        let sourceItemID: UUID?
        let displayTitle: String?
        let queue: [Track]
        let deferredItems: [URLItem]
    }

    private var historyStack: [PlaybackSnapshot] = []

    /// Snapshot for "Play All" / deferred group playback (repeat all).
    private var groupSessionURLItems: [URLItem]?
    /// Snapshot for resolved `playQueue` sessions (repeat all).
    private var groupSessionTracks: [Track]?

    public var upcomingTrack: Track? {
        queue.first
    }
    
    public var upcomingTitle: String? {
        queue.first?.title ?? deferredQueue.first?.title
    }
    
    public var nowPlayingTitle: String? {
        currentDisplayTitle ?? currentTrack?.title
    }

    private var deferredQueueResolver: ((URL) async throws -> Track)?
    private var deferredResolveTask: Task<Void, Never>?

    public init() {
        self.player = AVQueuePlayer()
        // Default true can leave the player stuck in "evaluating buffering rate" when the asset never delivers data (e.g. blocked stream).
        player.automaticallyWaitsToMinimizeStalling = false
        setupAudioSession()
        setupObservers()
        setupRemoteCommandCenter()
    }

    private func setupAudioSession() {
        // Not strictly required on macOS unless building Catalyst.
        // But good practice if bridging.
    }

    // MARK: - Media Remote / Now Playing Integration

    private func setupRemoteCommandCenter() {
        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.isEnabled = true
        commandCenter.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                if !self.isPlaying {
                    self.togglePlayPause()
                }
            }
            return .success
        }

        commandCenter.pauseCommand.isEnabled = true
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                if self.isPlaying {
                    self.togglePlayPause()
                }
            }
            return .success
        }

        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                self.togglePlayPause()
            }
            return .success
        }

        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                self.nextTrack()
            }
            return .success
        }

        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            Task { @MainActor in
                self.previousTrack()
            }
            return .success
        }

        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self,
                  let positionEvent = event as? MPChangePlaybackPositionCommandEvent
            else { return .commandFailed }
            let targetSeconds = positionEvent.positionTime
            Task { @MainActor in
                guard self.duration > 0 else { return }
                self.seek(to: targetSeconds / self.duration)
            }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        var info = [String: Any]()
        let title = nowPlayingTitle ?? "UPlay"
        info[MPMediaItemPropertyTitle] = title
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = progress * duration
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupObservers() {
        // Observe currently playing item
        player.publisher(for: \.timeControlStatus)
            .removeDuplicates()
            .sink { [weak self] status in
                print("\(Self.logPrefix) timeControlStatus=\(String(describing: status))")
                Task { @MainActor [weak self] in
                    self?.isPlaying = (status == .playing)
                    self?.updateNowPlayingInfo()
                }
            }
            .store(in: &cancellables)

        player.publisher(for: \.reasonForWaitingToPlay)
            .removeDuplicates()
            .sink { reason in
                if let reason {
                    print("\(Self.logPrefix) reasonForWaitingToPlay=\(String(describing: reason))")
                }
            }
            .store(in: &cancellables)

        // Observe item changes
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
            .sink { [weak self] notification in
                guard let self = self else { return }
                guard let item = notification.object as? AVPlayerItem, item === self.activePlayerItem else { return }
                print("\(Self.logPrefix) AVPlayerItemDidPlayToEndTime")
                Task { @MainActor [weak self] in
                    self?.handleNaturalTrackEnd()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)
            .sink { notification in
                let item = notification.object as? AVPlayerItem
                let err = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                print("\(Self.logPrefix) failedToPlayToEndTime item=\(String(describing: item)) error=\(String(describing: err))")
            }
            .store(in: &cancellables)

        // Time observer for progress
        let interval = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self, let currentItem = self.player.currentItem else { return }
            let duration = currentItem.duration.seconds
            if duration.isFinite && duration > 0 {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.duration = duration
                    self.progress = time.seconds / duration
                    self.refreshNavigationState()
                    self.updateNowPlayingInfo()
                }
            }
        }
    }

    private var cancellables = Set<AnyCancellable>()

    deinit {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
    }

    /// YouTube CDN URLs expect browser-like `Referer` / `Origin`; without them, `AVPlayer` often gets HTTP 403 and never starts.
    private static let avURLAssetHTTPHeaderFieldsKey = "AVURLAssetHTTPHeaderFieldsKey"

    private func playerItem(for streamURL: URL, youTubeVideoID: String? = nil) -> AVPlayerItem {
        let host = streamURL.host?.lowercased() ?? ""
        let needsYouTubeHeaders =
            host.contains("googlevideo.com")
            || host.contains("youtube.com")
            || host.contains("ytimg.com")
        guard needsYouTubeHeaders else {
            return AVPlayerItem(url: streamURL)
        }
        let referer: String
        if let id = youTubeVideoID, !id.isEmpty {
            referer = "https://www.youtube.com/watch?v=\(id)"
        } else {
            referer = "https://www.youtube.com/"
        }
        let headers: [String: String] = [
            "Referer": referer,
            "Origin": "https://www.youtube.com",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
        ]
        let asset = AVURLAsset(
            url: streamURL,
            options: [Self.avURLAssetHTTPHeaderFieldsKey: headers]
        )
        return AVPlayerItem(asset: asset)
    }

    /// Plays a single track immediately and clears any existing queue.
    public func playSingle(track: Track) {
        clearDeferredQueue()
        clearGroupSessionSnapshots()
        clearPlaybackHistory()
        startPlayback(with: track, clearResolvedQueue: true, sourceItemID: nil)
    }
    
    public func playSingle(track: Track, sourceItemID: UUID?) {
        clearDeferredQueue()
        clearGroupSessionSnapshots()
        clearPlaybackHistory()
        startPlayback(with: track, clearResolvedQueue: true, sourceItemID: sourceItemID)
    }
    
    /// Sets immediate title/source hint while a single-track stream is still resolving.
    public func setPendingSinglePlayHint(title: String, sourceItemID: UUID?) {
        clearDeferredQueueIfUnused()
        currentDisplayTitle = title
        currentSourceItemID = sourceItemID
    }
    
    public func clearPendingSinglePlayHint(sourceItemID: UUID?) {
        guard currentTrack == nil else { return }
        guard currentSourceItemID == sourceItemID else { return }
        currentDisplayTitle = nil
        currentSourceItemID = nil
    }

    /// Plays an ordered list of tracks starting from the first.
    public func playQueue(_ tracks: [Track], clearHistory: Bool = true) {
        clearDeferredQueue()
        if clearHistory {
            clearPlaybackHistory()
        }
        groupSessionURLItems = nil
        groupSessionTracks = tracks.isEmpty ? nil : tracks
        guard let firstTrack = tracks.first else { return }
        queue = Array(tracks.dropFirst())
        startPlayback(with: firstTrack, clearResolvedQueue: false, sourceItemID: nil)
    }

    /// Adds a track to the queue, or starts playback if currently idle.
    public func enqueue(track: Track) {
        clearDeferredQueueIfUnused()
        if player.currentItem == nil && currentTrack == nil {
            playSingle(track: track)
        } else {
            queue.append(track)
        }
    }
    
    /// Plays a queue lazily: resolve only the track needed for immediate playback,
    /// then resolve subsequent items one-by-one when each track completes.
    func playDeferredQueue(items: [URLItem], resolver: @escaping (URL) async throws -> Track) {
        clearDeferredQueue()
        clearPlaybackHistory()
        groupSessionTracks = nil
        groupSessionURLItems = items.isEmpty ? nil : items
        deferredQueue = items
        deferredQueueResolver = resolver
        queue.removeAll()
        currentTrack = nil
        currentSourceItemID = nil
        currentDisplayTitle = nil
        player.removeAllItems()
        progress = 0
        duration = 0
        resolveAndPlayNextDeferredItem()
        refreshNavigationState()
    }
    
    /// Backward-compatible entry point for existing callers.
    public func play(track: Track) {
        enqueue(track: track)
    }

    public func togglePlayPause() {
        if player.rate > 0 || isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if player.currentItem != nil {
                player.play()
                isPlaying = true
            } else if let track = currentTrack {
                // Rebuild the current item if it was cleared while preserving current track context.
                let playerItem = playerItem(for: track.streamURL, youTubeVideoID: track.id)
                player.replaceCurrentItem(with: playerItem)
                player.play()
                isPlaying = true
            } else if !queue.isEmpty {
                nextTrack()
            }
        }
    }

    public func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .one
        case .one: repeatMode = .all
        case .all: repeatMode = .off
        }
        refreshNavigationState()
    }

    /// Skip forward: next in queue, or wrap the current list when repeat-all is on; does not apply repeat-one.
    public func nextTrack() {
        if !queue.isEmpty {
            pushHistoryFromCurrentState()
            let track = queue.removeFirst()
            startPlayback(with: track, clearResolvedQueue: false, sourceItemID: nil)
            return
        }

        if !deferredQueue.isEmpty {
            pushHistoryFromCurrentState()
            resolveAndPlayNextDeferredItem()
            return
        }

        if repeatMode == .all, restartGroupSessionIfPossibleForUserSkip() {
            return
        }

        stopAtEndOfContent()
    }

    /// Go to the previous track, or restart the current track if far enough into playback.
    public func previousTrack() {
        if canRestartCurrentFromPreviousButton {
            seek(to: 0)
            return
        }
        guard let snap = historyStack.popLast() else { return }
        deferredResolveTask?.cancel()
        deferredResolveTask = nil
        queue = snap.queue
        deferredQueue = snap.deferredItems
        startPlayback(
            with: snap.track,
            clearResolvedQueue: false,
            sourceItemID: snap.sourceItemID,
            displayTitleOverride: snap.displayTitle
        )
    }

    private var canRestartCurrentFromPreviousButton: Bool {
        guard currentTrack != nil else { return false }
        let elapsed = progress * duration
        return duration > 0 && elapsed.isFinite && elapsed > Self.previousTrackSeekThresholdSeconds
    }

    private func handleNaturalTrackEnd() {
        if repeatMode == .one, currentTrack != nil {
            restartCurrentFromBeginning()
            return
        }

        if !queue.isEmpty {
            pushHistoryFromCurrentState()
            let track = queue.removeFirst()
            startPlayback(with: track, clearResolvedQueue: false, sourceItemID: nil)
            return
        }

        if !deferredQueue.isEmpty {
            pushHistoryFromCurrentState()
            resolveAndPlayNextDeferredItem()
            return
        }

        if repeatMode == .all, restartGroupSessionIfPossibleFromNaturalEnd() {
            return
        }

        stopAtEndOfContent()
    }

    private func restartCurrentFromBeginning() {
        guard let track = currentTrack else { return }
        // AVQueuePlayer has already removed the finished item, so we must
        // build a fresh AVPlayerItem rather than seeking the old one.
        let newItem = playerItem(for: track.streamURL, youTubeVideoID: track.id)
        activePlayerItem = newItem
        progress = 0
        player.replaceCurrentItem(with: newItem)
        player.play()
    }

    /// Repeat-all after the last track finishes: loop without growing history.
    @discardableResult
    private func restartGroupSessionIfPossibleFromNaturalEnd() -> Bool {
        if let items = groupSessionURLItems, !items.isEmpty, deferredQueueResolver != nil {
            deferredQueue = items
            resolveAndPlayNextDeferredItem()
            return true
        }
        if let tracks = groupSessionTracks, !tracks.isEmpty {
            playQueue(tracks, clearHistory: false)
            return true
        }
        
        // Fallback for ad-hoc session (e.g. single track or manually built queue)
        if currentTrack != nil || !historyStack.isEmpty {
            var tracks = historyStack.map { $0.track }
            if let current = currentTrack {
                tracks.append(current)
            }
            tracks.append(contentsOf: queue)
            
            if !tracks.isEmpty {
                playQueue(tracks, clearHistory: false)
                return true
            }
        }
        
        return false
    }

    /// Repeat-all when the user taps next on the last track: keep history so Previous can return.
    @discardableResult
    private func restartGroupSessionIfPossibleForUserSkip() -> Bool {
        if let items = groupSessionURLItems, !items.isEmpty, deferredQueueResolver != nil {
            pushHistoryFromCurrentState()
            deferredQueue = items
            resolveAndPlayNextDeferredItem()
            return true
        }
        if let tracks = groupSessionTracks, !tracks.isEmpty {
            pushHistoryFromCurrentState()
            playQueue(tracks, clearHistory: false)
            return true
        }
        
        // Fallback for ad-hoc session
        if currentTrack != nil || !historyStack.isEmpty {
            pushHistoryFromCurrentState()
            
            var tracks = historyStack.map { $0.track }
            tracks.append(contentsOf: queue)
            
            if !tracks.isEmpty {
                playQueue(tracks, clearHistory: false)
                return true
            }
        }
        
        return false
    }

    private func pushHistoryFromCurrentState() {
        guard let track = currentTrack else { return }
        historyStack.append(
            PlaybackSnapshot(
                track: track,
                sourceItemID: currentSourceItemID,
                displayTitle: currentDisplayTitle,
                queue: queue,
                deferredItems: deferredQueue
            )
        )
        refreshNavigationState()
    }

    private func clearPlaybackHistory() {
        historyStack.removeAll()
        refreshNavigationState()
    }

    private func refreshNavigationState() {
        let hasCurrent = currentTrack != nil
        let pastSeekBackThreshold =
            hasCurrent && duration > 0 && (progress * duration) > Self.previousTrackSeekThresholdSeconds
        canGoToPreviousTrack = hasCurrent && (pastSeekBackThreshold || !historyStack.isEmpty)

        // Next is available whenever there is a current track (advance, wrap with repeat-all, or stop).
        canGoToNextTrack = hasCurrent
    }

    private func clearGroupSessionSnapshots() {
        groupSessionURLItems = nil
        groupSessionTracks = nil
    }

    private func stopAtEndOfContent() {
        currentTrack = nil
        currentSourceItemID = nil
        currentDisplayTitle = nil
        activePlayerItem = nil
        player.removeAllItems()
        progress = 0
        duration = 0
        clearPlaybackHistory()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    
    private func clearDeferredQueue() {
        deferredResolveTask?.cancel()
        deferredResolveTask = nil
        deferredQueue.removeAll()
        currentDisplayTitle = nil
        deferredQueueResolver = nil
    }
    
    private func clearDeferredQueueIfUnused() {
        guard deferredQueue.isEmpty else { return }
        deferredResolveTask?.cancel()
        deferredResolveTask = nil
        deferredQueueResolver = nil
    }
    
    private func resolveAndPlayNextDeferredItem() {
        guard deferredResolveTask == nil else { return }
        guard !deferredQueue.isEmpty else {
            if currentTrack == nil {
                currentDisplayTitle = nil
            }
            return
        }
        guard let resolver = deferredQueueResolver else {
            currentTrack = nil
            currentSourceItemID = nil
            currentDisplayTitle = nil
            player.removeAllItems()
            progress = 0
            duration = 0
            return
        }
        let nextItem = deferredQueue.removeFirst()
        currentDisplayTitle = nextItem.title
        
        deferredResolveTask = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.deferredResolveTask = nil
                }
            }
            guard let self else { return }
            guard let url = URL(string: nextItem.urlString) else {
                await MainActor.run {
                    self.resolveAndPlayNextDeferredItem()
                }
                return
            }
            do {
                let track = try await resolver(url)
                await MainActor.run {
                    self.startPlayback(
                        with: track,
                        clearResolvedQueue: true,
                        sourceItemID: nextItem.id,
                        displayTitleOverride: nextItem.title
                    )
                }
            } catch {
                await MainActor.run {
                    self.resolveAndPlayNextDeferredItem()
                }
            }
        }
    }
    
    private func startPlayback(
        with track: Track,
        clearResolvedQueue: Bool,
        sourceItemID: UUID?,
        displayTitleOverride: String? = nil
    ) {
        let playerItem = playerItem(for: track.streamURL, youTubeVideoID: track.id)
        if clearResolvedQueue {
            queue.removeAll()
        }
        currentTrack = track
        currentSourceItemID = sourceItemID
        currentDisplayTitle = displayTitleOverride ?? track.title
        progress = 0
        duration = 0
        activePlayerItem = playerItem
        player.replaceCurrentItem(with: playerItem)
        player.play()
        refreshNavigationState()
    }

    public func seek(to percentage: Double) {
        guard let currentItem = player.currentItem else { return }
        let duration = currentItem.duration.seconds
        guard duration.isFinite else { return }

        let targetTime = CMTime(seconds: duration * percentage, preferredTimescale: 600)
        player.seek(to: targetTime) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNavigationState()
            }
        }
    }

    public func setVolume(_ volume: Float) {
        player.volume = volume
    }
}
