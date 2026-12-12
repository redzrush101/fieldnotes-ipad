import SwiftUI

struct NotebookView: View {
    @Environment(NotebookStore.self) private var notebook
    @State private var selection: UUID?
    @State private var searchText = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var filteredNotes: [Note] {
        guard !searchText.isEmpty else { return notebook.notes }
        return notebook.notes.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.body.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            noteList
                .navigationTitle("Fieldnotes")
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: createNote) {
                            Label("New note", systemImage: "square.and.pencil")
                        }
                        .accessibilityHint("Creates a note and opens it for editing")
                    }
                }
        } detail: {
            Group {
                if let selection, notebook.note(id: selection) != nil {
                    NoteDetailView(noteID: selection)
                        .id(selection)
                } else {
                    ContentUnavailableView(
                        "Choose a note",
                        systemImage: "note.text",
                        description: Text("Select a note or create a new one.")
                    )
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
        .navigationSplitViewStyle(.balanced)
        .searchable(text: $searchText, prompt: "Search notes")
        .onChange(of: notebook.notes.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) {
                self.selection = filteredNotes.first?.id ?? ids.first
            }
            if self.selection == nil {
                self.selection = filteredNotes.first?.id
            }
        }
        .onChange(of: searchText) { _, _ in
            if let selection, !filteredNotes.contains(where: { $0.id == selection }) {
                self.selection = filteredNotes.first?.id
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let error = notebook.persistenceError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
    }

    private var noteList: some View {
        List(selection: $selection) {
            if filteredNotes.isEmpty {
                Group {
                    if searchText.isEmpty {
                        ContentUnavailableView("No notes", systemImage: "note.text")
                    } else {
                        ContentUnavailableView.search(text: searchText)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredNotes, id: \.id) { note in
                    NavigationLink(value: note.id) {
                        NoteRow(note: note)
                    }
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .contextMenu {
                        Button("Delete note", systemImage: "trash", role: .destructive) {
                            delete(note)
                        }
                    }
                }
                .onDelete(perform: deleteNotes)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .navigationDestination(for: UUID.self) { id in
            NoteDetailView(noteID: id)
        }
    }

    private func createNote() {
        let id = notebook.createNote()
        selection = id
        searchText = ""
        columnVisibility = .all
    }

    private func delete(_ note: Note) {
        notebook.deleteNote(note.id)
        if selection == note.id {
            selection = filteredNotes.first(where: { $0.id != note.id })?.id
        }
    }

    private func deleteNotes(at offsets: IndexSet) {
        let ids = offsets.map { filteredNotes[$0].id }
        for id in ids { notebook.deleteNote(id) }
        if let selection, ids.contains(selection) {
            self.selection = filteredNotes.first?.id
        }
    }
}

private struct NoteRow: View {
    let note: Note

    private var preview: String {
        note.body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(note.title.isEmpty ? "Untitled note" : note.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(note.updatedAt, style: .date)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !preview.isEmpty {
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if note.drawingData != nil {
                Label("Sketch", systemImage: "scribble")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
