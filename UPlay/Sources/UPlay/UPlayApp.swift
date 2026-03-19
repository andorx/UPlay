import SwiftUI

@main
struct UPlayApp: App {
    @StateObject private var audioPlayer = AudioPlayerService()
    @StateObject private var ytService = YouTubeService()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(audioPlayer)
                .environmentObject(ytService)
                .frame(minWidth: 800, minHeight: 600)
        }
    }
}

