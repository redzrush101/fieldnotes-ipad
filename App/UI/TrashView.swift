import SwiftUI

/// The Recently Deleted list. Notes can be restored or permanently removed;
/// permanent removal always asks for confirmation first.
struct TrashView: View {
    @Environment(NotebookStore.self) private var notebook
    @Binding var selection: UUID?
    var searchText: String = ""

    @State private var notePendingPermanentDeletion: Note?

    private var notes: [Note] {
        notebook.trashedNotes(matching: searchText)
    }

    var body: some View {
        Group {
            if notes.isEmpty {
                if searchText.isEmpty {
                    ContentUnavailableView(
                        "No Deleted Notes",
                        systemImage: "trash",
                        description: Text("Notes you delete stay here until you restore or permanently delete them.")
                    )
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            } else {
                List(selection: $selection) {
                    ForEach(notes) { note in
                        TrashNoteRow(note: note, snippet: notebook.snippet(for: note))
                            .tag(note.id)
                            .contextMenu {
                                Button {
                                    restore(note)
                                } label: {
                                    Label("Restore", systemImage: "arrow.uturn.backward")
                                }
                                Button(role: .destructive) {
                                    notePendingPermanentDeletion = note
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
                                    notePendingPermanentDeletion = note
                                } label: {
                                    Label("Delete Permanently", systemImage: "trash.slash")
                                }
                            }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
        .confirmationDialog(
            Text("Delete Permanently?"),
            isPresented: Binding(
                get: { notePendingPermanentDeletion != nil },
                set: { isPresented in
                    if !isPresented { notePendingPermanentDeletion = nil }
                }
            ),
            titleVisibility: .visible,
            presenting: notePendingPermanentDeletion
        ) { note in
            Button(role: .destructive) {
                permanentlyDelete(note)
            } label: {
                Label("Delete Permanently", systemImage: "trash.slash")
            }
            Button("Cancel", role: .cancel) {
                notePendingPermanentDeletion = nil
            }
        } message: { note in
            Text("“\(displayTitle(for: note))” cannot be recovered after it is deleted.")
        }
        .navigationTitle("Recently Deleted")
    }

    private func restore(_ note: Note) {
        notebook.restoreNote(note.id)
        if selection == note.id {
            selection = notes.first(where: { $0.id != note.id })?.id
        }
    }

    private func permanentlyDelete(_ note: Note) {
        notebook.permanentlyDeleteNote(note.id)
        notePendingPermanentDeletion = nil
        if selection == note.id {
            selection = notes.first(where: { $0.id != note.id })?.id
        }
    }

    private func displayTitle(for note: Note) -> String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }
}

private struct TrashNoteRow: View {
    let note: Note
    let snippet: String

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(displayTitle)
                .font(.headline)
                .lineLimit(1)

            HStack(spacing: 6) {
                Text(NoteDateText.trashDate(for: note.deletedAt ?? note.updatedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                if !snippet.isEmpty {
                    Text(snippet)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
