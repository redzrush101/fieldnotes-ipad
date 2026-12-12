import SwiftUI

/// The folder column of the split view. Rows carry counts and folders can be
/// renamed or deleted from their context menu and swipe actions.
struct FolderSidebarView: View {
    @Environment(NotebookStore.self) private var notebook
    @Binding var selection: FolderSelection
    var onRenameFolder: (NoteFolder) -> Void
    var onDeleteFolder: (NoteFolder) -> Void

    var body: some View {
        List(selection: $selection) {
            sidebarRow(
                title: "All Notes",
                systemImage: "note.text",
                count: notebook.noteCount(in: nil)
            )
            .tag(FolderSelection.allNotes)

            Section {
                ForEach(notebook.folders) { folder in
                    sidebarRow(
                        title: folder.name,
                        systemImage: "folder",
                        count: notebook.noteCount(in: folder.id)
                    )
                    .tag(FolderSelection.folder(folder.id))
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
                .tag(FolderSelection.trash)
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
