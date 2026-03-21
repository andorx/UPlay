import SwiftUI

struct SongListView: View {
    @EnvironmentObject var groupStore: URLGroupStore
    @EnvironmentObject var ytService: YouTubeService

    var selection: SidebarSelection?

    @State private var inputURL: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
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
            HStack {
                TextField("Enter YouTube Video or Playlist URL", text: $inputURL)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .disabled(isLoading)

                Button(action: addRootURL) {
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

            if displayedItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary)
                    Text("No songs")
                        .font(.headline)
                    Text("Add a URL above or drag songs onto a group in the sidebar.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedSongID) {
                    ForEach(displayedItems) { item in
                        ItemRowView(item: item)
                            .tag(item.id)
                            .draggable(item.id.uuidString)
                    }
                }
            }
        }
        .navigationTitle(navigationTitle)
        .onChange(of: selection) { _ in
            selectedSongID = nil
        }
        .onChange(of: displayedItems.map(\.id)) { ids in
            if let id = selectedSongID, !ids.contains(id) {
                selectedSongID = nil
            }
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
                    inputURL = ""
                    isLoading = false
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
