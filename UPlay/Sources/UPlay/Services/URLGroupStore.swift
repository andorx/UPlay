import Foundation
import Combine

public final class URLGroupStore: ObservableObject, @unchecked Sendable {
    @Published var groups: [URLGroup] = [] {
        didSet { save() }
    }
    
    @Published var unassignedItems: [URLItem] = [] {
        didSet { save() }
    }

    private let fileURL: URL

    public init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDir = appSupport.appendingPathComponent("UPlay", isDirectory: true)

        // Ensure directory exists
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)

        self.fileURL = appDir.appendingPathComponent("groups.json")
        let (loadedGroups, loadedUnassigned) = Self.load(from: fileURL)
        self.groups = loadedGroups
        self.unassignedItems = loadedUnassigned
    }

    // MARK: - Persistence
    
    private struct StoreData: Codable {
        let groups: [URLGroup]
        let unassignedItems: [URLItem]
    }

    private static func load(from url: URL) -> ([URLGroup], [URLItem]) {
        guard let data = try? Data(contentsOf: url) else { return ([], []) }
        
        if let storeData = try? JSONDecoder().decode(StoreData.self, from: data) {
            return (storeData.groups, storeData.unassignedItems)
        } else if let oldGroups = try? JSONDecoder().decode([URLGroup].self, from: data) {
            return (oldGroups, [])
        }
        
        return ([], [])
    }

    private func save() {
        let storeData = StoreData(groups: groups, unassignedItems: unassignedItems)
        guard let data = try? JSONEncoder().encode(storeData) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Group Operations

    func addGroup(name: String) {
        groups.append(URLGroup(name: name))
    }

    func renameGroup(id: UUID, to newName: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].name = newName
    }

    func deleteGroup(id: UUID) {
        groups.removeAll(where: { $0.id == id })
    }

    // MARK: - Item Operations

    private func normalizedURLString(_ urlString: String) -> String {
        urlString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    func addItem(to groupID: UUID, urlString: String, title: String) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        let normalized = normalizedURLString(urlString)
        guard !normalized.isEmpty else { return }
        guard !groups[index].items.contains(where: { normalizedURLString($0.urlString) == normalized }) else { return }
        let item = URLItem(urlString: urlString, title: title)
        groups[index].items.append(item)
    }

    func removeItem(from groupID: UUID, itemID: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[index].items.removeAll(where: { $0.id == itemID })
    }
    
    // MARK: - Root / Move Operations
    
    func addRootItem(urlString: String, title: String) {
        let normalized = normalizedURLString(urlString)
        guard !normalized.isEmpty else { return }
        guard !unassignedItems.contains(where: { normalizedURLString($0.urlString) == normalized }) else { return }
        let item = URLItem(urlString: urlString, title: title)
        unassignedItems.append(item)
    }
    
    func removeRootItem(id: UUID) {
        unassignedItems.removeAll(where: { $0.id == id })
    }
    
    func moveItemToGroup(item: URLItem, groupID: UUID) {
        // Remove from root if present
        unassignedItems.removeAll(where: { $0.id == item.id })
        
        // Remove from any existing groups
        for i in 0..<groups.count {
            groups[i].items.removeAll(where: { $0.id == item.id })
        }
        
        // Add to the designated group
        if let index = groups.firstIndex(where: { $0.id == groupID }) {
            let normalized = normalizedURLString(item.urlString)
            if !groups[index].items.contains(where: { normalizedURLString($0.urlString) == normalized }) {
                groups[index].items.append(item)
            }
        }
    }
    
    func moveItemToRoot(item: URLItem) {
        // Remove from any existing groups
        for i in 0..<groups.count {
            groups[i].items.removeAll(where: { $0.id == item.id })
        }
        
        // Add to root if not present
        if !unassignedItems.contains(where: { $0.id == item.id }) {
            unassignedItems.append(item)
        }
    }

    /// Looks up a song across unassigned items and all groups (for drag-and-drop).
    func findItem(by id: UUID) -> URLItem? {
        if let item = unassignedItems.first(where: { $0.id == id }) {
            return item
        }
        for group in groups {
            if let item = group.items.first(where: { $0.id == id }) {
                return item
            }
        }
        return nil
    }
}
