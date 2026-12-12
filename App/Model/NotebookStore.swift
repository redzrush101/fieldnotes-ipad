import Foundation
import Observation

@MainActor
@Observable
final class NotebookStore {
    private(set) var notes: [Note] = []
    private(set) var folders: [NoteFolder] = []
    private(set) var persistenceError: String?

    private let directoryURL: URL
    private let fileURL: URL
    private var canWrite = true

    private var attachmentsDirectoryURL: URL {
        directoryURL.appendingPathComponent("attachments", isDirectory: true)
    }

    /// Creates a store in the app's Application Support directory. Supplying a
    /// directory is useful for isolated tests and previews.
    init(directoryURL: URL? = nil) {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)

        self.directoryURL = directoryURL ?? applicationSupport.appendingPathComponent(
            "Fieldnotes",
            isDirectory: true
        )
        self.fileURL = self.directoryURL.appendingPathComponent("notes.json")
        load()
    }

    func note(id: UUID) -> Note? {
        notes.first { $0.id == id }
    }

    // MARK: - Notes

    @discardableResult
    func createNote(in folderID: UUID? = nil) -> UUID {
        let note = Note(folderID: validFolderID(folderID))
        notes.insert(note, at: 0)
        persist()
        return note.id
    }

    func updateTitle(_ title: String, for id: UUID) {
        update(id: id) { $0.title = title }
    }

    func updateBody(_ body: String, for id: UUID) {
        update(id: id) { $0.body = body }
    }

    func updateDrawing(_ data: Data?, for id: UUID) {
        update(id: id) { $0.drawingData = data }
    }

    /// Stores an attributed/rich text representation while keeping the plain
    /// body in sync for search and for editors that only show text.
    func updateRichText(_ data: Data?, plainText: String, for id: UUID) {
        update(id: id) {
            $0.richTextData = data
            $0.body = plainText
        }
    }

    func setPinned(_ pinned: Bool, for id: UUID) {
        update(id: id) { $0.isPinned = pinned }
    }

    func setTags(_ tags: [String], for id: UUID) {
        update(id: id) { $0.tags = tags }
    }

    /// Moves a note to the trash. The note stays in `notes` so it can be
    /// restored; callers should hide notes whose `deletedAt` is not nil.
    func deleteNote(_ id: UUID) {
        update(id: id) { note in
            if note.deletedAt == nil {
                note.deletedAt = .now
            }
        }
    }

    func restoreNote(_ id: UUID) {
        update(id: id) { $0.deletedAt = nil }
    }

    /// Permanently removes a note and all of its attachment bytes. The
    /// original JSON is left untouched when it could not be read.
    func permanentlyDeleteNote(_ id: UUID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes.remove(at: index)
        if persist() {
            removeAttachments(for: id)
        }
    }

    // MARK: - Folders

    /// Creates a top-level folder. Kept for callers that predate subfolders.
    @discardableResult
    func createFolder(named name: String) -> UUID? {
        createFolder(named: name, in: nil)
    }

    /// Creates a folder inside `parentID`, or at the top level when it is nil.
    /// Names only need to be unique among siblings, so "Ideas" can exist both
    /// at the top level and inside "Work".
    @discardableResult
    func createFolder(named name: String, in parentID: UUID?) -> UUID? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        if let parentID, !folders.contains(where: { $0.id == parentID }) {
            return nil
        }
        guard !folders.contains(where: { folder in
            folder.parentID == parentID && folder.name.isSameFolderName(as: trimmedName)
        }) else {
            return nil
        }

        let folder = NoteFolder(name: trimmedName, parentID: parentID)
        folders.append(folder)
        persist()
        return folder.id
    }

    func renameFolder(_ id: UUID, to name: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        let parentID = folders[index].parentID
        guard !folders.enumerated().contains(where: { offset, folder in
            offset != index
                && folder.parentID == parentID
                && folder.name.isSameFolderName(as: trimmedName)
        }) else { return }
        guard folders[index].name != trimmedName else { return }

        folders[index].name = trimmedName
        persist()
    }

    /// Reparents a folder. Moving a folder into itself or one of its own
    /// descendants is ignored, as is a move that would duplicate a sibling
    /// name. Passing `nil` moves the folder back to the top level.
    func moveFolder(_ id: UUID, to parentID: UUID?) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        if let parentID {
            guard folders.contains(where: { $0.id == parentID }) else { return }
            guard !folderSubtreeIDs(rootedAt: id).contains(parentID) else { return }
        }
        guard folders[index].parentID != parentID else { return }
        guard !folders.contains(where: { folder in
            folder.id != id
                && folder.parentID == parentID
                && folder.name.isSameFolderName(as: folders[index].name)
        }) else { return }

        folders[index].parentID = parentID
        persist()
    }

    /// Removes a folder and every folder beneath it. Notes in the removed
    /// subtree move to the deleted folder's parent (the top level when it had
    /// none), so deleting a folder never deletes or orphans notes.
    func deleteFolder(_ id: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        let subtree = folderSubtreeIDs(rootedAt: id)
        // In a corrupt file a folder's parent can point back into its own
        // subtree; fall back to the top level rather than leaving notes in a
        // folder that is about to disappear.
        let destination = folders[index].parentID.flatMap { subtree.contains($0) ? nil : $0 }

        folders.removeAll { subtree.contains($0.id) }
        for noteIndex in notes.indices {
            if let folderID = notes[noteIndex].folderID, subtree.contains(folderID) {
                notes[noteIndex].folderID = destination
            }
        }
        persist()
    }

    /// Direct children of a folder, or the top-level folders when `parentID`
    /// is nil, ordered by name.
    func childFolders(of parentID: UUID?) -> [NoteFolder] {
        folders
            .filter { $0.parentID == parentID }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The full path of a folder, for example "Work/Ideas". Returns an empty
    /// string for an identifier that no longer exists.
    func folderPath(_ folderID: UUID) -> String {
        var names: [String] = []
        var currentID: UUID? = folderID
        var visited: Set<UUID> = []
        while let id = currentID, visited.insert(id).inserted {
            guard let folder = folders.first(where: { $0.id == id }) else { break }
            names.append(folder.name)
            currentID = folder.parentID
        }
        return names.reversed().joined(separator: "/")
    }

    /// Every folder identifier in the subtree rooted at `id`, including `id`.
    /// `visited` keeps corrupt (cyclic) saved data from looping forever.
    func folderSubtreeIDs(rootedAt id: UUID) -> Set<UUID> {
        var result: Set<UUID> = []
        var pending: [UUID] = [id]
        while let next = pending.popLast() {
            guard result.insert(next).inserted else { continue }
            for folder in folders where folder.parentID == next {
                pending.append(folder.id)
            }
        }
        return result
    }

    func moveNote(_ id: UUID, to folderID: UUID?) {
        guard note(id: id) != nil else { return }
        guard let destination = validFolderID(folderID) else {
            update(id: id) { $0.folderID = nil }
            return
        }
        update(id: id) { $0.folderID = destination }
    }

    // MARK: - Checklists

    func addChecklistItem(to id: UUID) {
        update(id: id) { $0.checklist.append(ChecklistItem()) }
    }

    func updateChecklistItem(_ id: UUID, text: String, for noteID: UUID) {
        update(id: noteID) { note in
            guard let index = note.checklist.firstIndex(where: { $0.id == id }) else { return }
            note.checklist[index].text = text
        }
    }

    func setChecklistItem(_ id: UUID, checked: Bool, for noteID: UUID) {
        update(id: noteID) { note in
            guard let index = note.checklist.firstIndex(where: { $0.id == id }) else { return }
            note.checklist[index].isChecked = checked
        }
    }

    func deleteChecklistItem(_ id: UUID, from noteID: UUID) {
        update(id: noteID) { note in
            note.checklist.removeAll { $0.id == id }
        }
    }

    // MARK: - Attachments

    func addAttachment(
        data: Data,
        filename: String,
        typeIdentifier: String,
        to noteID: UUID
    ) {
        guard note(id: noteID) != nil else { return }

        let attachment = NoteAttachment(
            filename: safeAttachmentFilename(filename),
            typeIdentifier: typeIdentifier
        )
        let destinationURL = attachmentFileURL(for: attachment, in: noteID)

        do {
            try FileManager.default.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            // .atomic writes a temporary file and renames it into place, so a
            // failed copy cannot leave a partially written attachment.
            try data.write(to: destinationURL, options: .atomic)
        } catch {
            persistenceError = "Could not save attachment: \(error.localizedDescription)"
            return
        }

        update(id: noteID) { $0.attachments.append(attachment) }
    }

    func removeAttachment(_ id: UUID, from noteID: UUID) {
        guard let note = note(id: noteID),
              let attachment = note.attachments.first(where: { $0.id == id }) else {
            return
        }

        let removed = update(id: noteID) { note in
            note.attachments.removeAll { $0.id == id }
        }
        // Only remove the bytes once the updated metadata is safely on disk.
        // If saving failed, leaving the file behind is safer than a dangling
        // attachment reference after the next launch.
        if removed {
            let fileURL = attachmentFileURL(for: attachment, in: noteID)
            try? FileManager.default.removeItem(at: fileURL)
            removeAttachmentDirectoryIfEmpty(for: noteID)
        }
    }

    func attachmentURL(_ id: UUID, in noteID: UUID) -> URL? {
        guard let note = note(id: noteID),
              let attachment = note.attachments.first(where: { $0.id == id }) else {
            return nil
        }

        let url = attachmentFileURL(for: attachment, in: noteID)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Internal storage

    @discardableResult
    private func update(id: UUID, change: (inout Note) -> Void) -> Bool {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        var note = notes[index]
        change(&note)
        guard note != notes[index] else { return false }
        note.updatedAt = .now
        notes.remove(at: index)
        notes.insert(note, at: 0)
        return persist()
    }

    private func validFolderID(_ folderID: UUID?) -> UUID? {
        guard let folderID else { return nil }
        return folders.contains(where: { $0.id == folderID }) ? folderID : nil
    }

    private func load() {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }

        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()

            // Earlier releases stored a bare [Note] array. Try that first so
            // those files migrate without losing identifiers or content.
            if let legacyNotes = try? decoder.decode([Note].self, from: data) {
                notes = legacyNotes
                folders = []
                return
            }

            let stored = try decoder.decode(StoredNotebook.self, from: data)
            notes = stored.notes
            folders = stored.folders
        } catch {
            // Never overwrite a file we could not understand.
            canWrite = false
            persistenceError = "Could not load notes: \(error.localizedDescription)"
        }
    }

    @discardableResult
    private func persist() -> Bool {
        guard canWrite else { return false }
        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(StoredNotebook(notes: notes, folders: folders))
            // Data.write(.atomic) replaces the file only after the complete
            // encoded document is ready, so a failed save leaves the old file.
            try data.write(to: fileURL, options: .atomic)
            persistenceError = nil
            return true
        } catch {
            persistenceError = "Could not save notes: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Attachment files

    private func attachmentFileURL(for attachment: NoteAttachment, in noteID: UUID) -> URL {
        let directory = attachmentsDirectoryURL
            .appendingPathComponent(noteID.uuidString, isDirectory: true)
        let storedName = "\(attachment.id.uuidString)-\(safeAttachmentFilename(attachment.filename))"
        return directory.appendingPathComponent(storedName)
    }

    private func removeAttachments(for noteID: UUID) {
        let directory = attachmentsDirectoryURL
            .appendingPathComponent(noteID.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
    }

    private func removeAttachmentDirectoryIfEmpty(for noteID: UUID) {
        let directory = attachmentsDirectoryURL
            .appendingPathComponent(noteID.uuidString, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: directory.path),
              contents.isEmpty else {
            return
        }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Keeps only a single, harmless path component. Attachment bytes are
    /// always stored under a generated identifier, never under the original
    /// name supplied by a document or a person.
    private func safeAttachmentFilename(_ filename: String) -> String {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let component = URL(fileURLWithPath: trimmed).lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "._- ")
        )
        let sanitizedScalars = component.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? Character(scalar) : "_"
        }
        var sanitized = String(sanitizedScalars)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if sanitized.isEmpty || sanitized == "." || sanitized == ".." {
            sanitized = "attachment"
        }
        if sanitized.count > 120 {
            sanitized = String(sanitized.prefix(120))
        }
        return sanitized
    }
}

private struct StoredNotebook: Codable {
    var notes: [Note]
    var folders: [NoteFolder]

    init(notes: [Note], folders: [NoteFolder]) {
        self.notes = notes
        self.folders = folders
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        notes = try container.decodeIfPresent([Note].self, forKey: .notes) ?? []
        folders = try container.decodeIfPresent([NoteFolder].self, forKey: .folders) ?? []
    }
}

private extension String {
    func isSameFolderName(as other: String) -> Bool {
        compare(other, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
