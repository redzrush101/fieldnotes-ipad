import SwiftUI

/// The folder column of the split view. Rows carry counts and folders can be
/// renamed or deleted from their context menu and swipe actions.
struct FolderSidebarView: View {
    @Environment(NotebookStore.self) private var notebook
    @Binding var selection: FolderSelection
    var onRenameFolder: (NoteFolder) -> Void
    var onDeleteFolder: (NoteFolder) -> Void

    var body: some View {
        List {
            sidebarRow(
                title: "All Notes",
                systemImage: "note.text",
                count: notebook.noteCount(in: nil)
            )
            .modifier(SidebarSelection(selection: $selection, value: .allNotes))

            Section {
                ForEach(notebook.folders) { folder in
                    sidebarRow(
                        title: folder.name,
                        systemImage: "folder",
                        count: notebook.noteCount(in: folder.id)
                    )
                    .modifier(SidebarSelection(selection: $selection, value: .folder(folder.id)))
                    .contextMenu {
                        Button {
                            onRenameFolder(folder)
                        } label: {
                            Label("Rename Folder", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            onDeleteFolder(folder)
                        } label: {
                            Label("Delete Folder", systemImage: "trash")
                        }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button {
                            onRenameFolder(folder)
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            onDeleteFolder(folder)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }

            Section {
                sidebarRow(
                    title: "Recently Deleted",
                    systemImage: "trash",
                    count: notebook.trashedNotes.count
                )
                .modifier(SidebarSelection(selection: $selection, value: .trash))
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(title: String, systemImage: String, count: Int) -> some View {
        Label {
            HStack(spacing: 8) {
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        } icon: {
            Image(systemName: systemImage)
        }
        .accessibilityLabel("\(title), \(count) note\(count == 1 ? "" : "s")")
    }
}

/// The content-based `List(selection:)` initializer with a non-optional
/// selection is unavailable on iOS, so the sidebar rows handle selection
/// themselves and draw the selected-row highlight.
private struct SidebarSelection: ViewModifier {
    @Binding var selection: FolderSelection
    let value: FolderSelection

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { selection = value }
            .listRowBackground(
                selection == value ? Color.accentColor.opacity(0.14) : Color.clear
            )
            .accessibilityAddTraits(selection == value ? .isSelected : [])
    }
}
