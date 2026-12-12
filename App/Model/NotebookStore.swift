import Foundation
import Observation

@MainActor
@Observable
final class NotebookStore {
    private(set) var notes: [Note] = []
    private(set) var persistenceError: String?

    private let directoryURL: URL
    private let fileURL: URL
    private var canWrite = true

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

    @discardableResult
    func createNote() -> UUID {
        let note = Note()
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

    func deleteNote(_ id: UUID) {
        guard notes.contains(where: { $0.id == id }) else { return }
        notes.removeAll { $0.id == id }
        persist()
    }

    private func update(id: UUID, change: (inout Note) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var note = notes[index]
        change(&note)
        guard note != notes[index] else { return }
        note.updatedAt = .now
        notes.remove(at: index)
        notes.insert(note, at: 0)
        persist()
    }

    private func load() {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }

        do {
            let data = try Data(contentsOf: fileURL)
            notes = try JSONDecoder().decode([Note].self, from: data)
        } catch {
            canWrite = false
            persistenceError = "Could not load notes: \(error.localizedDescription)"
        }
    }

    private func persist() {
        guard canWrite else { return }
        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(notes)
            // Data.write(.atomic) replaces the file only after the complete
            // encoded document is ready, so a failed save leaves the old file.
            try data.write(to: fileURL, options: .atomic)
            persistenceError = nil
        } catch {
            persistenceError = "Could not save notes: \(error.localizedDescription)"
        }
    }
}
