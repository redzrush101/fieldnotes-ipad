import Foundation

/// How the notes list is ordered. Pinned notes always stay above the rest,
/// whichever order is chosen for the remaining notes.
enum SortOrder: String, CaseIterable, Identifiable {
    case dateEdited
    case dateCreated
    case titleAscending
    case titleDescending

    var id: String { rawValue }
}

/// Read-only views over the notebook. Keeping ordering, filtering and row
/// previews here means the sidebar, note list and trash all agree on what a
/// note looks like without duplicating the rules in each view.
extension NotebookStore {
    /// Notes that are not in the trash, most important first. A folder
    /// identifier limits the result to that folder; `nil` means every folder.
    /// Pinned notes come first, then the notes in the requested sort order.
    func visibleNotes(
        in folderID: UUID? = nil,
        sortedBy sortOrder: SortOrder = .dateEdited
    ) -> [Note] {
        notes
            .filter { $0.deletedAt == nil }
            .filter { folderID == nil || $0.folderID == folderID }
            .sorted { Self.noteListOrder($0, $1, sortOrder: sortOrder) }
    }

    /// Case-insensitive search over titles, bodies and tags. An empty query
    /// behaves like `visibleNotes(in:)` so the list keeps its normal order.
    func search(
        _ query: String,
        in folderID: UUID? = nil,
        sortedBy sortOrder: SortOrder = .dateEdited
    ) -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return visibleNotes(in: folderID, sortedBy: sortOrder) }
        return visibleNotes(in: folderID, sortedBy: sortOrder)
            .filter { Self.note($0, matches: trimmed) }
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
    /// `folderID` is `nil`. With `includingSubfolders` the count covers the
    /// folder's whole subtree. Trashed notes are never counted.
    func noteCount(in folderID: UUID? = nil, includingSubfolders: Bool = false) -> Int {
        let scopedFolderIDs: Set<UUID>?
        if let folderID {
            scopedFolderIDs = includingSubfolders
                ? folderSubtreeIDs(rootedAt: folderID)
                : [folderID]
        } else {
            scopedFolderIDs = nil
        }

        return notes.filter { note in
            guard note.deletedAt == nil else { return false }
            guard let scopedFolderIDs else { return true }
            guard let noteFolderID = note.folderID else { return false }
            return scopedFolderIDs.contains(noteFolderID)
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

    /// Full path of the folder that holds the note ("Work/Ideas"), or `nil`
    /// for unfiled notes.
    func folderName(for note: Note) -> String? {
        guard let folderID = note.folderID else { return nil }
        let path = folderPath(folderID)
        return path.isEmpty ? nil : path
    }

    // MARK: - Ordering and matching

    private static func noteListOrder(
        _ lhs: Note,
        _ rhs: Note,
        sortOrder: SortOrder
    ) -> Bool {
        // Pinned notes form a section of their own at the top of the list,
        // regardless of which order is chosen for everything else.
        if lhs.isPinned != rhs.isPinned { return lhs.isPinned }

        switch sortOrder {
        case .dateEdited:
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        case .dateCreated:
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        case .titleAscending:
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
        case .titleDescending:
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedDescending }
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func note(_ note: Note, matches query: String) -> Bool {
        note.title.localizedCaseInsensitiveContains(query)
            || note.body.localizedCaseInsensitiveContains(query)
            || note.tags.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
