import Foundation
import AVFoundation
import Combine

public final class AudioPlayerService: ObservableObject, @unchecked Sendable {
    private static let logPrefix = "[AudioPlayerService]"

    private var player: AVQueuePlayer
    private var timeObserverToken: Any?
    private var itemDebugCancellables = Set<AnyCancellable>()

    @Published public var currentTrack: Track?
    @Published public var queue: [Track] = []
    @Published public var isPlaying: Bool = false
    @Published public var progress: Double = 0.0 // 0.0 to 1.0
    @Published public var duration: Double = 0.0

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
                    self?.nextTrack()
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

    public func play(track: Track) {
        let playerItem = playerItem(for: track.streamURL, youTubeVideoID: track.id)

        if currentTrack == nil {
            currentTrack = track
            player.replaceCurrentItem(with: playerItem)
            player.play()
        } else {
            queue.append(track)
            // If the player is currently idle and the queue was empty, start it:
            if player.currentItem == nil {
                nextTrack()
            }
        }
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

    public func nextTrack() {
        guard !queue.isEmpty else {
            currentTrack = nil
            player.removeAllItems()
            progress = 0
            return
        }

        let track = queue.removeFirst()
        currentTrack = track
        let playerItem = playerItem(for: track.streamURL, youTubeVideoID: track.id)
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
