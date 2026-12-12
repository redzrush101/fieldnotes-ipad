import SwiftUI

/// The Recently Deleted list. Notes can be restored or permanently removed;
/// permanent removal always asks for confirmation first. "Delete All" empties
/// the whole trash after a single confirmation.
struct TrashView: View {
    @Environment(NotebookStore.self) private var notebook
    @Binding var selection: UUID?
    var searchText: String = ""

    @State private var confirmation: TrashConfirmation?

    private var notes: [Note] {
        notebook.trashedNotes(matching: searchText)
    }

    private var allTrashedNotes: [Note] {
        notebook.trashedNotes
    }

    var body: some View {
        Group {
            if notes.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .toolbar {
            if !allTrashedNotes.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Delete All", role: .destructive) {
                        confirmation = .deleteAll(count: allTrashedNotes.count)
                    }
                    .accessibilityHint("Permanently deletes every note in Recently Deleted")
                }
            }
        }
        .confirmationDialog(
            Text(confirmationTitle),
            isPresented: Binding(
                get: { confirmation != nil },
                set: { isPresented in
                    if !isPresented { confirmation = nil }
                }
            ),
            titleVisibility: .visible,
            presenting: confirmation
        ) { value in
            switch value {
            case .deleteAll:
                Button("Delete All", role: .destructive) {
                    permanentlyDeleteAll()
                }
            case .delete(let note):
                Button("Delete Permanently", role: .destructive) {
                    permanentlyDelete(note)
                }
            }
            Button("Cancel", role: .cancel) {
                confirmation = nil
            }
        } message: { value in
            switch value {
            case .deleteAll(let count):
                Text(
                    "\(count) deleted note\(count == 1 ? "" : "s") cannot be recovered after they are deleted."
                )
            case .delete(let note):
                Text("“\(displayTitle(for: note))” cannot be recovered after it is deleted.")
            }
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(notes) { note in
                TrashNoteRow(note: note)
                    .tag(note.id)
                    .contextMenu {
                        Button {
                            restore(note)
                        } label: {
                            Label("Restore", systemImage: "arrow.uturn.backward")
                        }
                        Button(role: .destructive) {
                            confirmation = .delete(note)
                        } label: {
                            Label("Delete Permanently", systemImage: "trash.slash")
                        }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button {
                            restore(note)
                        } label: {
                            Label("Restore", systemImage: "arrow.uturn.backward")
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            confirmation = .delete(note)
                        } label: {
                            Label("Delete Permanently", systemImage: "trash.slash")
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemBackground))
    }

    @ViewBuilder
    private var emptyState: some View {
        if searchText.isEmpty {
            NotesEmptyState(
                title: "No Deleted Notes",
                systemImage: "trash",
                message: "Notes you delete stay here for 30 days before they are permanently removed."
            )
        } else {
            NotesEmptyState(
                title: "No Results",
                systemImage: "magnifyingglass",
                message: "No deleted notes match “\(searchText)”."
            )
        }
    }

    private var confirmationTitle: String {
        switch confirmation {
        case .deleteAll:
            return "Delete All Notes?"
        case .delete:
            return "Delete Permanently?"
        case nil:
            return ""
        }
    }

    private func restore(_ note: Note) {
        notebook.restoreNote(note.id)
        if selection == note.id {
            selection = notes.first(where: { $0.id != note.id })?.id
        }
    }

    private func permanentlyDelete(_ note: Note) {
        notebook.permanentlyDeleteNote(note.id)
        confirmation = nil
        if selection == note.id {
            selection = notes.first(where: { $0.id != note.id })?.id
        }
    }

    private func permanentlyDeleteAll() {
        for note in allTrashedNotes {
            notebook.permanentlyDeleteNote(note.id)
        }
        confirmation = nil
        selection = nil
    }

    private func displayTitle(for note: Note) -> String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }
}

private enum TrashConfirmation: Identifiable {
    case deleteAll(count: Int)
    case delete(Note)

    var id: String {
        switch self {
        case .deleteAll:
            return "delete-all"
        case .delete(let note):
            return "delete-\(note.id.uuidString)"
        }
    }
}

private struct TrashNoteRow: View {
    let note: Note

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(displayTitle)
                .font(.headline)
                .lineLimit(1)

            Text(NoteDateText.trashDate(for: note.deletedAt ?? note.updatedAt))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
