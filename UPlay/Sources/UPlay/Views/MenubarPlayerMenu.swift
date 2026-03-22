import AppKit
import SwiftUI

struct MenubarPlayerMenu: View {
    @EnvironmentObject private var audioPlayer: AudioPlayerService

    private var canResumePlayback: Bool {
        audioPlayer.currentTrack != nil || !audioPlayer.queue.isEmpty
    }

    private var nowPlayingTitle: String {
        audioPlayer.currentTrack?.title ?? "No song playing"
    }

    var body: some View {
        Text(nowPlayingTitle)
            .lineLimit(1)

        Divider()

        Button(audioPlayer.isPlaying ? "Pause" : "Play") {
            audioPlayer.togglePlayPause()
        }
        .disabled(!audioPlayer.isPlaying && !canResumePlayback)

        Divider()

        Button("Show UPlay") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.forEach { $0.makeKeyAndOrderFront(nil) }
        }
    }
}

struct MenubarExtraLabel: View {
    @ObservedObject var audioPlayer: AudioPlayerService

    var body: some View {
        Label {
            Text("UPlay")
        } icon: {
            Image(systemName: audioPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
        }
        .labelStyle(.iconOnly)
    }
}
