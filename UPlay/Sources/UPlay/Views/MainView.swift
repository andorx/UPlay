import SwiftUI

struct MainView: View {
    @EnvironmentObject var audioPlayer: AudioPlayerService
    @EnvironmentObject var ytService: YouTubeService
    
    @State private var inputURL: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    
    var body: some View {
        NavigationSplitView {
            List {
                NavigationLink("All Tracks", value: "all")
            }
            .navigationTitle("Playlists")
        } detail: {
            VStack(spacing: 0) {
                // Header / Input
                HStack {
                    TextField("Enter YouTube Video or Playlist URL", text: $inputURL)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .disabled(isLoading)
                    
                    Button {
                        loadURL()
                    } label: {
                        if isLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Add")
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(inputURL.isEmpty || isLoading)
                }
                .padding()
                
                if let errorMessage = errorMessage {
                    Text(errorMessage)
                        .foregroundColor(.red)
                        .font(.caption)
                        .padding(.horizontal)
                }
                
                // Track List
                List(audioPlayer.queue) { track in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(track.title).font(.headline)
                            Text(track.author).font(.subheadline).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(action: {
                            audioPlayer.play(track: track)
                        }) {
                            Image(systemName: "play.circle.fill")
                                .font(.title2)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(.accentColor)
                    }
                    .padding(.vertical, 4)
                }

                // Bottom Player
                PlayerView()
            }
            .navigationTitle("Now Playing")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button(action: { audioPlayer.queue.removeAll() }) {
                        Image(systemName: "trash")
                    }
                    .help("Clear Queue")
                }
            }
        }
    }
    
    private func loadURL() {
        guard let url = URL(string: inputURL) else {
            errorMessage = "Invalid URL"
            return
        }
        
        errorMessage = nil
        isLoading = true
        
        Task {
            do {
                let track = try await ytService.fetchTrack(from: url)
                DispatchQueue.main.async {
                    self.audioPlayer.play(track: track)
                    self.inputURL = ""
                    self.isLoading = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }
}

struct MainView_Previews: PreviewProvider {
    static var previews: some View {
        MainView()
            .environmentObject(AudioPlayerService())
            .environmentObject(YouTubeService())
    }
}
