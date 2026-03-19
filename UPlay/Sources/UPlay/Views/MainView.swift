import SwiftUI

struct MainView: View {
    @EnvironmentObject var audioPlayer: AudioPlayerService
    @EnvironmentObject var ytService: YouTubeService
    @EnvironmentObject var groupStore: URLGroupStore
    
    @State private var inputURL: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    
    @State private var isAddingGroup = false
    @State private var newGroupName = ""
    @State private var renamingGroupID: UUID?
    @State private var renameText = ""
    
    var body: some View {
        VStack(spacing: 0) {
            // Top input section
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
            
            // List of Groups and Unassigned Items
            List {
                Section {
                    ForEach(groupStore.groups) { group in
                        DisclosureGroup {
                            ForEach(group.items) { item in
                                ItemRowView(item: item)
                            }
                            .onDelete { offsets in
                                for index in offsets {
                                    groupStore.removeItem(from: group.id, itemID: group.items[index].id)
                                }
                            }
                        } label: {
                            Label(group.name, systemImage: "folder.fill")
                                .contextMenu {
                                    Button("Rename…") {
                                        renameText = group.name
                                        renamingGroupID = group.id
                                    }
                                    Divider()
                                    Button("Delete", role: .destructive) {
                                        groupStore.deleteGroup(id: group.id)
                                    }
                                }
                        }
                    }
                } header: {
                    HStack {
                        Text("Groups")
                        Spacer()
                        Button(action: { isAddingGroup = true }) {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(PlainButtonStyle())
                        .help("Add Group")
                    }
                }
                
                Section("Unassigned Tracks") {
                    ForEach(groupStore.unassignedItems) { item in
                        ItemRowView(item: item)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            groupStore.removeRootItem(id: groupStore.unassignedItems[index].id)
                        }
                    }
                }
            }
            
            // Bottom Player
            PlayerView()
        }
        .navigationTitle("UPlay Library")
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
                    self.inputURL = ""
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                }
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
    
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.title).font(.headline)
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
                Button("Unassigned Tracks") {
                    groupStore.moveItemToRoot(item: item)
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
        
        Task {
            do {
                let track = try await ytService.fetchTrack(from: url)
                await MainActor.run {
                    audioPlayer.play(track: track)
                    isPlayingLoading = false
                }
            } catch {
                await MainActor.run {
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
