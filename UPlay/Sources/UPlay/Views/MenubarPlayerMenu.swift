import AppKit
import SwiftUI

struct MenubarPlayerMenu: View {
    @EnvironmentObject private var audioPlayer: AudioPlayerService

    private var canResumePlayback: Bool {
        audioPlayer.currentTrack != nil || !audioPlayer.queue.isEmpty
    }

    var body: some View {
        Button("Play") {
            audioPlayer.togglePlayPause()
        }
        .disabled(audioPlayer.isPlaying || !canResumePlayback)

        Button("Pause") {
            audioPlayer.togglePlayPause()
        }
        .disabled(!audioPlayer.isPlaying)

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
