import Foundation
import AVFoundation
import Combine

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

    private var player: AVQueuePlayer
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
    }

    private func setupAudioSession() {
        // Not strictly required on macOS unless building Catalyst.
        // But good practice if bridging.
    }

    private func setupObservers() {
        // Observe currently playing item
        player.publisher(for: \.timeControlStatus)
            .removeDuplicates()
            .sink { [weak self] status in
                print("\(Self.logPrefix) timeControlStatus=\(String(describing: status))")
                Task { @MainActor [weak self] in
                    self?.isPlaying = (status == .playing)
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
                guard let item = notification.object as? AVPlayerItem, item == self.player.currentItem else { return }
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
                    self?.duration = duration
                    self?.progress = time.seconds / duration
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
        startPlayback(with: track, clearResolvedQueue: true, sourceItemID: nil)
    }
    
    public func playSingle(track: Track, sourceItemID: UUID?) {
        clearDeferredQueue()
        clearGroupSessionSnapshots()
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
    public func playQueue(_ tracks: [Track]) {
        clearDeferredQueue()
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
    }

    /// Skip forward: next in queue, or wrap the current list when repeat-all is on; does not apply repeat-one.
    public func nextTrack() {
        if !queue.isEmpty {
            let track = queue.removeFirst()
            startPlayback(with: track, clearResolvedQueue: false, sourceItemID: nil)
            return
        }

        if !deferredQueue.isEmpty {
            resolveAndPlayNextDeferredItem()
            return
        }

        if repeatMode == .all, restartGroupSessionIfPossible() {
            return
        }

        stopAtEndOfContent()
    }

    private func handleNaturalTrackEnd() {
        if repeatMode == .one, currentTrack != nil {
            restartCurrentFromBeginning()
            return
        }

        if !queue.isEmpty {
            let track = queue.removeFirst()
            startPlayback(with: track, clearResolvedQueue: false, sourceItemID: nil)
            return
        }

        if !deferredQueue.isEmpty {
            resolveAndPlayNextDeferredItem()
            return
        }

        if repeatMode == .all, restartGroupSessionIfPossible() {
            return
        }

        stopAtEndOfContent()
    }

    private func restartCurrentFromBeginning() {
        guard currentTrack != nil else { return }
        player.seek(to: .zero) { [weak self] finished in
            guard let self, finished else { return }
            Task { @MainActor in
                self.player.play()
                self.isPlaying = true
            }
        }
    }

    @discardableResult
    private func restartGroupSessionIfPossible() -> Bool {
        if let items = groupSessionURLItems, !items.isEmpty, deferredQueueResolver != nil {
            deferredQueue = items
            resolveAndPlayNextDeferredItem()
            return true
        }
        if let tracks = groupSessionTracks, !tracks.isEmpty {
            playQueue(tracks)
            return true
        }
        return false
    }

    private func clearGroupSessionSnapshots() {
        groupSessionURLItems = nil
        groupSessionTracks = nil
    }

    private func stopAtEndOfContent() {
        currentTrack = nil
        currentSourceItemID = nil
        currentDisplayTitle = nil
        player.removeAllItems()
        progress = 0
        duration = 0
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
        player.replaceCurrentItem(with: playerItem)
        player.play()
    }

    public func seek(to percentage: Double) {
        guard let currentItem = player.currentItem else { return }
        let duration = currentItem.duration.seconds
        guard duration.isFinite else { return }

        let targetTime = CMTime(seconds: duration * percentage, preferredTimescale: 600)
        player.seek(to: targetTime)
    }

    public func setVolume(_ volume: Float) {
        player.volume = volume
    }
}
