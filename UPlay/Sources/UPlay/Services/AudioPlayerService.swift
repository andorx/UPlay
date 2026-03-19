import Foundation
import AVFoundation
import Combine

public final class AudioPlayerService: ObservableObject, @unchecked Sendable {
    private var player: AVQueuePlayer
    private var timeObserverToken: Any?
    
    @Published public var currentTrack: Track?
    @Published public var queue: [Track] = []
    @Published public var isPlaying: Bool = false
    @Published public var progress: Double = 0.0 // 0.0 to 1.0
    @Published public var duration: Double = 0.0
    
    public init() {
        self.player = AVQueuePlayer()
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
            .sink { [weak self] status in
                Task { @MainActor [weak self] in
                    self?.isPlaying = (status == .playing)
                }
            }
            .store(in: &cancellables)
        
        // Observe item changes
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
            .sink { [weak self] notification in
                guard let self = self else { return }
                guard let item = notification.object as? AVPlayerItem, item == self.player.currentItem else { return }
                Task { @MainActor [weak self] in
                    self?.nextTrack()
                }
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
    
    public func play(track: Track) {
        let playerItem = AVPlayerItem(url: track.streamURL)
        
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
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            if player.currentItem != nil {
                player.play()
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
        let playerItem = AVPlayerItem(url: track.streamURL)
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
