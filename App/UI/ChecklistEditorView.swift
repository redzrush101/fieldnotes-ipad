import SwiftUI

/// The interactive checklist that belongs to a note. Every edit is written
/// through the store's checklist API so the checklist survives relaunches.
struct ChecklistEditorView: View {
    @Environment(NotebookStore.self) private var notebook
    let noteID: UUID

    @FocusState private var focusedItemID: UUID?

    init(noteID: UUID) {
        self.noteID = noteID
    }

    private var items: [ChecklistItem] {
        notebook.note(id: noteID)?.checklist ?? []
    }

    var body: some View {
        NoteSectionCard(title: "Checklist", systemImage: "checklist") {
            HStack {
                Text(NoteFormatting.checklistSummary(items))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    addItem()
                } label: {
                    Label("Add item", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Add checklist item")
            }

            if items.isEmpty {
                Text("No checklist items yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { item in
                        row(for: item)
                        if item.id != items.last?.id {
                            Divider()
                                .padding(.leading, 34)
                        }
                    }
                }
            }
        }
    }

    private func row(for item: ChecklistItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                notebook.setChecklistItem(item.id, checked: !item.isChecked, for: noteID)
            } label: {
                Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isChecked ? Color.accentColor : Color.secondary)
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isChecked ? "Mark item incomplete" : "Mark item complete")

            TextField(
                "Item",
                text: Binding(
                    get: {
                        notebook.note(id: noteID)?
                            .checklist
                            .first(where: { $0.id == item.id })?
                            .text ?? ""
                    },
                    set: { notebook.updateChecklistItem(item.id, text: $0, for: noteID) }
                )
            )
            .focused($focusedItemID, equals: item.id)
            .foregroundStyle(item.isChecked ? Color.secondary : Color.primary)
            .submitLabel(.next)
            .onSubmit { addItem() }
            .accessibilityLabel(item.text.isEmpty ? "Checklist item" : item.text)

            Button {
                notebook.deleteChecklistItem(item.id, from: noteID)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete checklist item")
        }
        .padding(.vertical, 4)
    }

    private func addItem() {
        notebook.addChecklistItem(to: noteID)
        guard let lastID = notebook.note(id: noteID)?.checklist.last?.id else { return }
        // Let the new row appear before moving focus to it.
        Task { @MainActor in
            focusedItemID = lastID
        }
    }
}
