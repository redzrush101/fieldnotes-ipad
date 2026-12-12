import SwiftUI

struct NoteDetailView: View {
    @Environment(NotebookStore.self) private var notebook
    let noteID: UUID

    @FocusState private var titleFocused: Bool

    private var note: Note? { notebook.note(id: noteID) }

    var body: some View {
        Group {
            if let note {
                detail(for: note)
            } else {
                ContentUnavailableView("Note deleted", systemImage: "trash")
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let note {
                    Text(note.updatedAt, format: .dateTime.month(.abbreviated).day().year())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Last edited \(note.updatedAt.formatted(date: .long, time: .shortened))")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive, action: { notebook.deleteNote(noteID) }) {
                        Label("Delete note", systemImage: "trash")
                    }
                } label: {
                    Label("Note options", systemImage: "ellipsis.circle")
                }
                .accessibilityLabel("Note options")
            }
        }
    }

    private func detail(for note: Note) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                TextField("Untitled note", text: titleBinding)
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .onSubmit { titleFocused = false }
                    .accessibilityLabel("Note title")

                TextEditor(text: bodyBinding)
                    .font(.system(.body, design: .serif))
                    .lineSpacing(5)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180)
                    .accessibilityLabel("Note text")
                    .overlay(alignment: .topLeading) {
                        if note.body.isEmpty {
                            Text("Note text")
                                .font(.system(.body, design: .serif))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }

                InkCanvas(noteID: noteID, drawingData: note.drawingData) { id, data in
                    notebook.updateDrawing(data, for: id)
                }
                .frame(minHeight: 310)
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(note.title.isEmpty ? "Untitled note" : note.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { notebook.note(id: noteID)?.title ?? "" },
            set: { notebook.updateTitle($0, for: noteID) }
        )
    }

    private var bodyBinding: Binding<String> {
        Binding(
            get: { notebook.note(id: noteID)?.body ?? "" },
            set: { notebook.updateBody($0, for: noteID) }
        )
    }
}
