import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var groupStore: URLGroupStore
    @Binding var selection: SidebarSelection?
    var onRename: (UUID, String) -> Void
    var onNewGroup: () -> Void

    var body: some View {
        List(selection: $selection) {
            Section {
                sidebarRow(
                    title: "Unassigned Songs",
                    systemImage: "music.note.list",
                    count: groupStore.unassignedItems.count
                )
                .tag(SidebarSelection.unassigned)
                .contentShape(Rectangle())
                .dropDestination(for: String.self) { strings, _ in
                    handleDrop(strings, to: .unassigned)
                }
            }

            Section("Groups") {
                ForEach(groupStore.groups) { group in
                    sidebarRow(
                        title: group.name,
                        systemImage: "folder.fill",
                        count: group.items.count
                    )
                    .tag(SidebarSelection.group(group.id))
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { strings, _ in
                        handleDrop(strings, to: .group(group.id))
                    }
                    .contextMenu {
                        Button("Rename…") {
                            onRename(group.id, group.name)
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            groupStore.deleteGroup(id: group.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: onNewGroup) {
                    Label("New Group", systemImage: "folder.badge.plus")
                }
                .help("Create a new group")
            }
        }
    }

    private func sidebarRow(title: String, systemImage: String, count: Int) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Text("\(count)")
                .font(.caption)
                .foregroundColor(.secondary)
                .monospacedDigit()
        }
    }

    private func handleDrop(_ strings: [String], to target: SidebarSelection) -> Bool {
        guard let idString = strings.first, let uuid = UUID(uuidString: idString),
              let item = groupStore.findItem(by: uuid) else { return false }
        switch target {
        case .unassigned:
            groupStore.moveItemToRoot(item: item)
        case .group(let groupID):
            groupStore.moveItemToGroup(item: item, groupID: groupID)
        }
        return true
    }
}
