import SwiftUI

struct SongListView: View {
    @EnvironmentObject var groupStore: URLGroupStore
    @EnvironmentObject var ytService: YouTubeService
    @EnvironmentObject var audioPlayer: AudioPlayerService

    var selection: SidebarSelection?

    @State private var isPresentingAddURL = false
    @State private var isPlayAllLoading = false
    @State private var playAllErrorMessage: String?
    /// Drives list row selection highlight for the active song row.
    @State private var selectedSongID: UUID?

    private var displayedItems: [URLItem] {
        switch selection ?? .unassigned {
        case .unassigned:
            return groupStore.unassignedItems
        case .group(let id):
            return groupStore.groups.first(where: { $0.id == id })?.items ?? []
        }
    }

    private var navigationTitle: String {
        switch selection ?? .unassigned {
        case .unassigned:
            return "Unassigned Songs"
        case .group(let id):
            return groupStore.groups.first(where: { $0.id == id })?.name ?? "Group"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let playAllErrorMessage {
                Text(playAllErrorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.top, 8)
            }

            if displayedItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary)
                    Text("No songs")
                        .font(.headline)
                    Text("Tap + to add a YouTube URL, or drag songs onto a group in the sidebar.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedSongID) {
                    ForEach(displayedItems) { item in
                        ItemRowView(item: item)
                            .tag(item.id)
                            .draggable(item.id.uuidString)
                            .listRowBackground(
                                audioPlayer.currentSourceItemID == item.id
                                    ? Color.accentColor.opacity(0.14)
                                    : Color.clear
                            )
                    }
                }
            }
        }
        .navigationTitle(navigationTitle)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: playDisplayedItemsInOrder) {
                    if isPlayAllLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Play All", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                }
                .disabled(displayedItems.isEmpty || isPlayAllLoading)
                .help("Play the current list in order")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    isPresentingAddURL = true
                } label: {
                    Label("Add YouTube URL", systemImage: "plus")
                }
                .help("Add a video or playlist URL")
            }
        }
        .sheet(isPresented: $isPresentingAddURL) {
            AddYouTubeURLSheet(isPresented: $isPresentingAddURL)
                .environmentObject(groupStore)
                .environmentObject(ytService)
        }
        .onChange(of: selection) { _ in
            selectedSongID = nil
            playAllErrorMessage = nil
        }
        .onChange(of: displayedItems.map(\.id)) { ids in
            if let id = selectedSongID, !ids.contains(id) {
                selectedSongID = nil
            }
        }
    }
    
    private func playDisplayedItemsInOrder() {
        let items = displayedItems
        guard !items.isEmpty else { return }

        playAllErrorMessage = nil
        isPlayAllLoading = false
        audioPlayer.playDeferredQueue(items: items) { url in
            try await ytService.fetchTrack(from: url)
        }
    }
}

// MARK: - Add URL sheet

private struct AddYouTubeURLSheet: View {
    @EnvironmentObject var groupStore: URLGroupStore
    @EnvironmentObject var ytService: YouTubeService
    @Binding var isPresented: Bool

    @State private var inputURL: String = ""
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add YouTube URL")
                .font(.headline)

            TextField("Video or playlist URL", text: $inputURL)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .frame(minWidth: 360)
                .disabled(isLoading)
                .onSubmit { addRootURL() }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundColor(.red)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Button(action: addRootURL) {
                    if isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Add")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
            }
        }
        .padding(24)
        .onAppear {
            inputURL = ""
            errorMessage = nil
            isLoading = false
        }
    }

    private func addRootURL() {
        let trimmed = inputURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            errorMessage = "Invalid URL"
            return
        }

        errorMessage = nil
        isLoading = true

        Task {
            do {
                let title = try await ytService.fetchTitle(from: url)
                await MainActor.run {
                    groupStore.addRootItem(urlString: trimmed, title: title)
                    isLoading = false
                    isPresented = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }
}
