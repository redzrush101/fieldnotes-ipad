import SwiftUI

/// The folder column of the split view. Folders form a tree: rows with
/// children can be expanded, and indentation shows depth. Each folder shows a
/// count that includes its subfolders. Rows can be renamed or deleted and new
/// subfolders can be created from their context menu.
struct FolderSidebarView: View {
    @Environment(NotebookStore.self) private var notebook
    @Binding var selection: FolderSelection
    var onNewSubfolder: (NoteFolder) -> Void
    var onRenameFolder: (NoteFolder) -> Void
    var onDeleteFolder: (NoteFolder) -> Void

    /// Folders whose children are currently visible. Ancestors of the
    /// selection are expanded automatically so the selected row can be seen.
    @State private var expandedFolderIDs: Set<UUID> = []

    var body: some View {
        List {
            sidebarRow(
                title: "All Notes",
                systemImage: "note.text",
                count: notebook.noteCount(in: nil)
            )
            .modifier(SidebarSelection(selection: $selection, value: .allNotes))

            Section {
                ForEach(visibleFolderRows) { row in
                    folderRow(row)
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
        .onAppear { expandAncestors(of: selection) }
        .onChange(of: selection) { _, newSelection in
            expandAncestors(of: newSelection)
        }
    }

    // MARK: - Rows

    private func folderRow(_ row: FolderRow) -> some View {
        let isExpanded = expandedFolderIDs.contains(row.folder.id)

        return HStack(spacing: 6) {
            if row.hasChildren {
                Button {
                    toggleExpansion(row.folder.id)
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse subfolders" : "Expand subfolders")
            } else {
                Color.clear
                    .frame(width: 14, height: 22)
            }

            sidebarRow(
                title: row.folder.name,
                systemImage: isExpanded && row.hasChildren ? "folder.fill" : "folder",
                count: notebook.noteCount(
                    in: row.folder.id,
                    includingSubfolders: true
                )
            )
        }
        .padding(.leading, CGFloat(row.depth) * 14)
        .modifier(SidebarSelection(selection: $selection, value: .folder(row.folder.id)))
        .contextMenu {
            Button {
                onNewSubfolder(row.folder)
            } label: {
                Label("New Subfolder", systemImage: "folder.badge.plus")
            }
            Button {
                onRenameFolder(row.folder)
            } label: {
                Label("Rename Folder", systemImage: "pencil")
            }
            Button(role: .destructive) {
                onDeleteFolder(row.folder)
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                onRenameFolder(row.folder)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .tint(.blue)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                onDeleteFolder(row.folder)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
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

    // MARK: - Tree state

    /// A flattened snapshot of the folder tree: only rows whose ancestors are
    /// expanded, each with its indentation depth.
    private struct FolderRow: Identifiable {
        let folder: NoteFolder
        let depth: Int
        let hasChildren: Bool

        var id: UUID { folder.id }
    }

    private var visibleFolderRows: [FolderRow] {
        var rows: [FolderRow] = []
        appendRows(parentID: nil, depth: 0, to: &rows)
        return rows
    }

    private func appendRows(parentID: UUID?, depth: Int, to rows: inout [FolderRow]) {
        for folder in notebook.childFolders(of: parentID) {
            let hasChildren = !notebook.childFolders(of: folder.id).isEmpty
            rows.append(FolderRow(folder: folder, depth: depth, hasChildren: hasChildren))
            if expandedFolderIDs.contains(folder.id) {
                appendRows(parentID: folder.id, depth: depth + 1, to: &rows)
            }
        }
    }

    private func toggleExpansion(_ id: UUID) {
        if expandedFolderIDs.contains(id) {
            expandedFolderIDs.remove(id)
        } else {
            expandedFolderIDs.insert(id)
        }
    }

    private func expandAncestors(of selection: FolderSelection) {
        guard case .folder(let id) = selection else { return }
        var visited: Set<UUID> = []
        var current = notebook.folders.first { $0.id == id }?.parentID
        while let parentID = current, visited.insert(parentID).inserted {
            expandedFolderIDs.insert(parentID)
            current = notebook.folders.first { $0.id == parentID }?.parentID
        }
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
