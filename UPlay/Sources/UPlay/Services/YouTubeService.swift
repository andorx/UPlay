import Foundation
import YouTubeKit
import Combine

public struct Track: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let author: String
    public let streamURL: URL
    public let thumbnailURL: URL?

    public init(id: String, title: String, author: String, streamURL: URL, thumbnailURL: URL?) {
        self.id = id
        self.title = title
        self.author = author
        self.streamURL = streamURL
        self.thumbnailURL = thumbnailURL
    }
}

public final class YouTubeService: ObservableObject, @unchecked Sendable {
    public init() {}

    /// Parses a YouTube URL and retrieves only the metadata (e.g. title) to avoid processing overhead for tracks.
    public func fetchTitle(from url: URL) async throws -> String {
        let yt = YouTube(url: url)
        let metadata = try await yt.metadata
        return metadata?.title ?? "Unknown Title"
    }

    /// Parses a YouTube URL and returns a playable Track containing the direct audio stream URL.
    public func fetchTrack(from url: URL) async throws -> Track {
        let yt = YouTube(url: url)

        // Fetch metadata
        let metadata = try await yt.metadata
        let title = metadata?.title ?? "Unknown Title"
        let thumb = metadata?.thumbnail?.url

        // Fetch streams
        let streams = try await yt.streams

        // Prefer AAC/m4a over WebM/Opus for AVPlayer on Apple platforms; then bitrate.
        func playbackPriority(_ s: YouTubeKit.Stream) -> (Int, Int, Int, Int) {
            let aac = (s.audioCodec == .mp4a) ? 1 : 0
            let notWebm = (s.fileExtension == .webm) ? 0 : 1
            let progressive = s.includesVideoAndAudioTrack ? 1 : 0
            let br = s.averageBitrate ?? 0
            return (aac, notWebm, progressive, br)
        }

        // Prefer streams that are natively playable and include audio
        guard let bestAudioStream = streams
            .filter({ $0.includesAudioTrack && $0.isNativelyPlayable })
            .sorted(by: { playbackPriority($0) > playbackPriority($1) })
            .first ?? streams.filter({ $0.includesAudioTrack }).first
        else {
            throw NSError(domain: "YouTubeService", code: 1, userInfo: [NSLocalizedDescriptionKey: "No suitable audio stream found"])
        }

        return Track(
            id: yt.videoID,
            title: title,
            author: "YouTube", // YouTube metadata in this library doesn't easily expose author, we mock it or extract if possible
            streamURL: bestAudioStream.url,
            thumbnailURL: thumb
        )
    }
}
