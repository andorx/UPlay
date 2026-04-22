import AppKit
import SwiftUI

struct MenubarPlayerMenu: View {
    @EnvironmentObject private var audioPlayer: AudioPlayerService

    private var canResumePlayback: Bool {
        audioPlayer.currentTrack != nil || !audioPlayer.queue.isEmpty || !audioPlayer.deferredQueue.isEmpty
    }

    private var nowPlayingTitle: String {
        audioPlayer.nowPlayingTitle ?? "No song playing"
    }

    private var upNextTitle: String? {
        audioPlayer.upcomingTitle
    }

    var body: some View {
        Text(nowPlayingTitle)
            .lineLimit(1)

        if let upNextTitle {
            Text("Up next: \(upNextTitle)")
                .lineLimit(1)
                .foregroundColor(.secondary)
        }

        Divider()

        Button(audioPlayer.isPlaying ? "Pause" : "Play") {
            audioPlayer.togglePlayPause()
        }
        .disabled(!audioPlayer.isPlaying && !canResumePlayback)

        Divider()

        Picker(
            "Repeat",
            selection: Binding(
                get: { audioPlayer.repeatMode },
                set: { audioPlayer.repeatMode = $0 }
            )
        ) {
            ForEach(RepeatMode.allCases, id: \.self) { mode in
                Text(mode.menuLabel).tag(mode)
            }
        }
        .pickerStyle(.inline)

        Divider()

        Button("Show UPlay") {
            showMainWindow()
        }

        Divider()

        Button("Quit UPlay") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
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
