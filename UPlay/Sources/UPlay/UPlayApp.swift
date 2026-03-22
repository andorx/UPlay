import SwiftUI

@main
struct UPlayApp: App {
    @StateObject private var audioPlayer = AudioPlayerService()
    @StateObject private var ytService = YouTubeService()
    @StateObject private var groupStore = URLGroupStore()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(audioPlayer)
                .environmentObject(ytService)
                .environmentObject(groupStore)
                .frame(minWidth: 800, minHeight: 600)
        }

        MenuBarExtra {
            MenubarPlayerMenu()
                .environmentObject(audioPlayer)
        } label: {
            MenubarExtraLabel(audioPlayer: audioPlayer)
        }
    }
}

