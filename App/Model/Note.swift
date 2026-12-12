import Foundation

struct Note: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var body: String
    var updatedAt: Date
    var drawingData: Data?

    init(
        id: UUID = UUID(),
        title: String = "",
        body: String = "",
        updatedAt: Date = .now,
        drawingData: Data? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.updatedAt = updatedAt
        self.drawingData = drawingData
    }
}
