import SwiftUI

struct PlayerView: View {
    @EnvironmentObject var audioPlayer: AudioPlayerService
    @State private var isDraggingSlider = false
    @State private var sliderValue: Double = 0.0
    @State private var volume: Float = 1.0

    var body: some View {
        VStack(spacing: 0) {
            // Progress Bar (acts as divider)
            VStack(spacing: 4) {
                let binding = Binding<Double>(
                    get: { self.isDraggingSlider ? self.sliderValue : audioPlayer.progress },
                    set: { self.sliderValue = $0 }
                )
                Slider(value: binding, in: 0...1) { editing in
                    isDraggingSlider = editing
                    if !editing {
                        audioPlayer.seek(to: sliderValue)
                    }
                }
                .controlSize(.mini)
                .padding(.top, -6)

                HStack {
                    Text(formatTime(seconds: audioPlayer.progress * audioPlayer.duration))
                    Spacer()
                    Text(formatTime(seconds: audioPlayer.duration))
                }
                .font(.caption2)
                .foregroundColor(.secondary)
                .padding(.horizontal)
            }

            HStack(spacing: 20) {
                // Track Info
                HStack {
                    if let current = audioPlayer.currentTrack {
                        // We're skipping AsyncImage for macOS 12 compatibility issues or just simplicity
                        // but MacOS 13 supports it.
                        AsyncImage(url: current.thumbnailURL) { phase in
                            switch phase {
                            case .empty: Color.gray.frame(width: 40, height: 40)
                            case .success(let image): image.resizable().scaledToFill().frame(width: 40, height: 40).clipped().cornerRadius(4)
                            case .failure: Color.red.frame(width: 40, height: 40)
                            @unknown default: EmptyView()
                            }
                        }
                        .frame(width: 40, height: 40)

                        VStack(alignment: .leading) {
                            Text(current.title).font(.body).lineLimit(1).frame(maxWidth: 200, alignment: .leading)
                            Text(current.author).font(.caption).foregroundColor(.secondary).lineLimit(1)
                            if let upcomingTitle = audioPlayer.upcomingTitle {
                                Text("Up next: \(upcomingTitle)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: 200, alignment: .leading)
                            }
                        }
                    } else {
                        Color.gray.frame(width: 40, height: 40).cornerRadius(4)
                        VStack(alignment: .leading) {
                            Text(audioPlayer.nowPlayingTitle ?? "No track")
                                .font(.body)
                                .foregroundColor(.secondary)
                            if let upcomingTitle = audioPlayer.upcomingTitle {
                                Text("Up next: \(upcomingTitle)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: 200, alignment: .leading)
                            }
                        }
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Controls
                HStack(spacing: 16) {
                    Button(action: {
                        audioPlayer.previousTrack()
                    }) {
                        Image(systemName: "backward.fill").font(.title2)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(!audioPlayer.canGoToPreviousTrack)
                    .help(previousButtonHelp)

                    Button(action: {
                        audioPlayer.togglePlayPause()
                    }) {
                        Image(systemName: audioPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 32))
                    }
                    .buttonStyle(PlainButtonStyle())

                    Button(action: {
                        audioPlayer.nextTrack()
                    }) {
                        Image(systemName: "forward.fill").font(.title2)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(!audioPlayer.canGoToNextTrack)
                    .help(nextButtonHelp)

                }

                // Volume
                HStack {
                    Spacer()
                    Button(action: {
                        audioPlayer.cycleRepeatMode()
                    }) {
                        Image(systemName: repeatIconName(for: audioPlayer.repeatMode))
                            .font(.title2)
                            .foregroundColor(repeatIconAccent(for: audioPlayer.repeatMode) ? .accentColor : .secondary)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help(repeatHelp(for: audioPlayer.repeatMode))
                    Image(systemName: "speaker.wave.1.fill").font(.caption)
                    Slider(value: $volume, in: 0...1)
                        .onChange(of: volume) { newValue in
                            audioPlayer.setVolume(newValue)
                        }
                        .controlSize(.small)
                        .frame(width: 80)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal)
            .padding(.bottom)
            .padding(.top, 8)
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func formatTime(seconds: Double) -> String {
        guard seconds.isFinite && !seconds.isNaN else { return "0:00" }
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private func repeatIconName(for mode: RepeatMode) -> String {
        switch mode {
        case .off: return "repeat"
        case .one: return "repeat.1"
        case .all: return "repeat"
        }
    }

    private func repeatIconAccent(for mode: RepeatMode) -> Bool {
        mode != .off
    }

    private func repeatHelp(for mode: RepeatMode) -> String {
        switch mode {
        case .off: return "Repeat off — click to repeat one track"
        case .one: return "Repeat one — click to repeat all in list"
        case .all: return "Repeat all in list — click to turn off"
        }
    }

    private var previousButtonHelp: String {
        guard audioPlayer.canGoToPreviousTrack else {
            return "Previous track (not available)"
        }
        let elapsed = audioPlayer.progress * audioPlayer.duration
        if audioPlayer.duration > 0, elapsed > AudioPlayerService.previousTrackSeekThresholdSeconds {
            return "Jump to start of this track"
        }
        return "Previous track"
    }

    private var nextButtonHelp: String {
        audioPlayer.canGoToNextTrack
            ? "Next track"
            : "Next track (not available)"
    }
}

struct PlayerView_Previews: PreviewProvider {
    static var previews: some View {
        PlayerView()
            .environmentObject(AudioPlayerService())
            .frame(width: 600)
    }
}
