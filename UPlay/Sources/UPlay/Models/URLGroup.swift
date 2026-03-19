import Foundation

struct URLItem: Identifiable, Codable, Equatable {
    let id: UUID
    var urlString: String
    var title: String

    init(id: UUID = UUID(), urlString: String, title: String) {
        self.id = id
        self.urlString = urlString
        self.title = title
    }
}

struct URLGroup: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var items: [URLItem]

    init(id: UUID = UUID(), name: String, items: [URLItem] = []) {
        self.id = id
        self.name = name
        self.items = items
    }
}
