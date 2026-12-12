import Foundation

struct NoteFolder: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    /// The folder this one lives in, or `nil` for a top-level folder.
    var parentID: UUID?

    init(id: UUID = UUID(), name: String, parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case parentID
    }

    // Folders saved before subfolders existed have no `parentID`. Treating a
    // missing value as a top-level folder keeps those files loading unchanged.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
    }
}

struct ChecklistItem: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    var isChecked: Bool

    init(id: UUID = UUID(), text: String = "", isChecked: Bool = false) {
        self.id = id
        self.text = text
        self.isChecked = isChecked
    }
}

struct NoteAttachment: Identifiable, Codable, Equatable {
    let id: UUID
    let filename: String
    let typeIdentifier: String

    init(id: UUID = UUID(), filename: String, typeIdentifier: String) {
        self.id = id
        self.filename = filename
        self.typeIdentifier = typeIdentifier
    }
}

struct Note: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var body: String
    /// When the note was first created. Notes saved before this field existed
    /// decode it from their `updatedAt` so ordering stays deterministic.
    let createdAt: Date
    var updatedAt: Date
    var drawingData: Data?
    var folderID: UUID?
    var isPinned: Bool
    var tags: [String]
    var deletedAt: Date?
    var checklist: [ChecklistItem]
    var attachments: [NoteAttachment]
    var richTextData: Data?

    init(
        id: UUID = UUID(),
        title: String = "",
        body: String = "",
        createdAt: Date? = nil,
        updatedAt: Date = .now,
        drawingData: Data? = nil,
        folderID: UUID? = nil,
        isPinned: Bool = false,
        tags: [String] = [],
        deletedAt: Date? = nil,
        checklist: [ChecklistItem] = [],
        attachments: [NoteAttachment] = [],
        richTextData: Data? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.createdAt = createdAt ?? updatedAt
        self.updatedAt = updatedAt
        self.drawingData = drawingData
        self.folderID = folderID
        self.isPinned = isPinned
        self.tags = tags
        self.deletedAt = deletedAt
        self.checklist = checklist
        self.attachments = attachments
        self.richTextData = richTextData
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case body
        case createdAt
        case updatedAt
        case drawingData
        case folderID
        case isPinned
        case tags
        case deletedAt
        case checklist
        case attachments
        case richTextData
    }

    // Notes saved by earlier versions contain only the original fields. Decode
    // missing fields with empty defaults so an existing notes.json keeps
    // working without changing any saved identifiers or content.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .now
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? updatedAt
        drawingData = try container.decodeIfPresent(Data.self, forKey: .drawingData)
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
        checklist = try container.decodeIfPresent([ChecklistItem].self, forKey: .checklist) ?? []
        attachments = try container.decodeIfPresent([NoteAttachment].self, forKey: .attachments) ?? []
        richTextData = try container.decodeIfPresent(Data.self, forKey: .richTextData)
    }
}
