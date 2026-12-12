import Foundation

/// Read-only views over the notebook. Keeping ordering, filtering and row
/// previews here means the sidebar, note list and trash all agree on what a
/// note looks like without duplicating the rules in each view.
extension NotebookStore {
    /// Notes that are not in the trash, most important first. A folder
    /// identifier limits the result to that folder; `nil` means every folder.
    /// Pinned notes come first, then the most recently edited notes.
    func visibleNotes(in folderID: UUID? = nil) -> [Note] {
        notes
            .filter { $0.deletedAt == nil }
            .filter { folderID == nil || $0.folderID == folderID }
            .sorted(by: Self.noteListOrder)
    }

    /// Case-insensitive search over titles, bodies and tags. An empty query
    /// behaves like `visibleNotes(in:)` so the list keeps its normal order.
    func search(_ query: String, in folderID: UUID? = nil) -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return visibleNotes(in: folderID) }
        return visibleNotes(in: folderID).filter { Self.note($0, matches: trimmed) }
    }

    /// The pinned subset of `visibleNotes(in:)`, in the same order.
    func pinnedNotes(in folderID: UUID? = nil) -> [Note] {
        visibleNotes(in: folderID).filter(\.isPinned)
    }

    /// Notes in the trash, most recently deleted first.
    var trashedNotes: [Note] {
        notes
            .filter { $0.deletedAt != nil }
            .sorted { lhs, rhs in
                let left = lhs.deletedAt ?? .distantPast
                let right = rhs.deletedAt ?? .distantPast
                if left != right { return left > right }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    /// Trashed notes filtered by the same case-insensitive search as the list.
    func trashedNotes(matching query: String) -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trashedNotes }
        return trashedNotes.filter { Self.note($0, matches: trimmed) }
    }

    /// Number of non-trashed notes in a folder, or in the whole notebook when
    /// `folderID` is `nil`. Trashed notes are never counted.
    func noteCount(in folderID: UUID? = nil) -> Int {
        notes.filter { note in
            note.deletedAt == nil && (folderID == nil || note.folderID == folderID)
        }.count
    }

    /// The one-line preview shown under a note's title. The first non-empty
    /// body line wins; otherwise the checklist progress is summarized.
    func snippet(for note: Note) -> String {
        let firstBodyLine = note.body
            .components(separatedBy: .newlines)
            .lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        if let firstBodyLine {
            return firstBodyLine
        }

        guard !note.checklist.isEmpty else { return "" }
        let completed = note.checklist.filter(\.isChecked).count
        return "\(completed) of \(note.checklist.count) completed"
    }

    /// Name of the folder that holds the note, or `nil` for unfiled notes.
    func folderName(for note: Note) -> String? {
        guard let folderID = note.folderID else { return nil }
        return folders.first { $0.id == folderID }?.name
    }

    // MARK: - Ordering and matching

    private static func noteListOrder(_ lhs: Note, _ rhs: Note) -> Bool {
        if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func note(_ note: Note, matches query: String) -> Bool {
        note.title.localizedCaseInsensitiveContains(query)
            || note.body.localizedCaseInsensitiveContains(query)
            || note.tags.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
