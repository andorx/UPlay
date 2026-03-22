import SwiftUI

enum SidebarSelection: Hashable {
    case unassigned
    case group(UUID)
}

struct MainView: View {
    @EnvironmentObject var groupStore: URLGroupStore

    @State private var selection: SidebarSelection? = .unassigned

    @State private var isAddingGroup = false
    @State private var newGroupName = ""
    @State private var renamingGroupID: UUID?
    @State private var renameText = ""

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                SidebarView(
                    selection: $selection,
                    onRename: { groupID, currentName in
                        renameText = currentName
                        renamingGroupID = groupID
                    },
                    onNewGroup: { isAddingGroup = true }
                )
            } detail: {
                NavigationStack {
                    SongListView(selection: selection)
                }
            }
            .onChange(of: groupStore.groups) { newGroups in
                if case .group(let id)? = selection, !newGroups.contains(where: { $0.id == id }) {
                    selection = .unassigned
                }
            }

            PlayerView()
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $isAddingGroup) {
            GroupNameSheet(title: "New Group", name: $newGroupName) {
                if !newGroupName.trimmingCharacters(in: .whitespaces).isEmpty {
                    groupStore.addGroup(name: newGroupName.trimmingCharacters(in: .whitespaces))
                }
                newGroupName = ""
                isAddingGroup = false
            } onCancel: {
                newGroupName = ""
                isAddingGroup = false
            }
        }
        .sheet(item: $renamingGroupID) { groupID in
            GroupNameSheet(title: "Rename Group", name: $renameText) {
                if !renameText.trimmingCharacters(in: .whitespaces).isEmpty {
                    groupStore.renameGroup(id: groupID, to: renameText.trimmingCharacters(in: .whitespaces))
                }
                renamingGroupID = nil
            } onCancel: {
                renamingGroupID = nil
            }
        }
    }
}

// MARK: - Row View for URL Items
struct ItemRowView: View {
    @EnvironmentObject var audioPlayer: AudioPlayerService
    @EnvironmentObject var ytService: YouTubeService
    @EnvironmentObject var groupStore: URLGroupStore

    let item: URLItem
    @State private var isPlayingLoading: Bool = false
    @State private var errorMessage: String?
    
    private var isCurrentPlayingItem: Bool {
        audioPlayer.currentSourceItemID == item.id
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                HStack(spacing: 6) {
                    if isCurrentPlayingItem {
                        Image(systemName: "waveform")
                            .font(.caption)
                            .foregroundColor(.accentColor)
                    }
                    Text(item.title).font(.headline)
                }
                Text(item.urlString).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()

            if let error = errorMessage {
                Text(error)
                    .foregroundColor(.red)
                    .font(.caption)
                    .lineLimit(1)
            }

            if isPlayingLoading {
                ProgressView().controlSize(.small)
            } else {
                Button(action: playItem) {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(PlainButtonStyle())
                .foregroundColor(.accentColor)
                .disabled(isCurrentPlayingItem)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Menu("Move to Group…") {
                ForEach(groupStore.groups) { group in
                    Button(group.name) {
                        groupStore.moveItemToGroup(item: item, groupID: group.id)
                    }
                }
                Divider()
                Button("Unassigned Songs") {
                    groupStore.moveItemToRoot(item: item)
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                groupStore.removeRootItem(id: item.id)
                for group in groupStore.groups {
                    groupStore.removeItem(from: group.id, itemID: item.id)
                }
            }
        }
    }

    private func playItem() {
        guard let url = URL(string: item.urlString) else {
            errorMessage = "Invalid URL"
            return
        }

        errorMessage = nil
        isPlayingLoading = true
        audioPlayer.setPendingSinglePlayHint(title: item.title, sourceItemID: item.id)

        Task {
            do {
                let track = try await ytService.fetchTrack(from: url)
                await MainActor.run {
                    audioPlayer.playSingle(track: track, sourceItemID: item.id)
                    isPlayingLoading = false
                }
            } catch {
                await MainActor.run {
                    audioPlayer.clearPendingSinglePlayHint(sourceItemID: item.id)
                    errorMessage = error.localizedDescription
                    isPlayingLoading = false
                }
            }
        }
    }
}

// MARK: - Sheet for naming/renaming groups
private struct GroupNameSheet: View {
    let title: String
    @Binding var name: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(title)
                .font(.headline)

            TextField("Group name", text: $name)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .frame(width: 250)
                .onSubmit { onConfirm() }

            HStack(spacing: 12) {
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("OK", action: onConfirm).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}

struct MainView_Previews: PreviewProvider {
    static var previews: some View {
        MainView()
            .environmentObject(AudioPlayerService())
            .environmentObject(YouTubeService())
            .environmentObject(URLGroupStore())
    }
}
