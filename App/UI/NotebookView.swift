import SwiftUI

/// What the notes column is showing: every note, one folder, or the trash.
enum FolderSelection: Hashable {
    case allNotes
    case folder(UUID)
    case trash
}

/// The three-column iPad shell: folders on the left, the note list in the
/// middle and the selected note on the right.
struct NotebookView: View {
    @Environment(NotebookStore.self) private var notebook
    @State private var folderSelection: FolderSelection = .allNotes
    @State private var selectedNoteID: UUID?
    @State private var searchText = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    @AppStorage("notesSortOrder") private var sortOrder: SortOrder = .dateEdited
    @AppStorage("notesLayout") private var notesLayout: NotesLayout = .list

    @State private var folderSheet: FolderSheet?
    @State private var folderNameDraft = ""
    @State private var folderPendingDeletion: NoteFolder?
    @State private var showingDeleteFolderConfirmation = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            FolderSidebarView(
                selection: $folderSelection,
                onNewSubfolder: presentNewSubfolder,
                onRenameFolder: presentRenameFolder,
                onDeleteFolder: presentDeleteFolderConfirmation
            )
            .navigationTitle("Folders")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    folderMenu
                }
            }
        } content: {
            notesColumn
        } detail: {
            detailColumn
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            if selectedNoteID == nil {
                selectedNoteID = listedNotes.first?.id
            }
        }
        .onChange(of: folderSelection) { _, _ in
            searchText = ""
        }
        .onChange(of: listedNotes.map(\.id)) { _, ids in
            if let selectedNoteID, ids.contains(selectedNoteID) { return }
            selectedNoteID = ids.first
        }
        .onChange(of: notebook.folders.map(\.id)) { _, ids in
            if case .folder(let id) = folderSelection, !ids.contains(id) {
                folderSelection = .allNotes
            }
        }
        .alert(
            Text(folderSheet?.title ?? "Folder"),
            isPresented: Binding(
                get: { folderSheet != nil },
                set: { isPresented in
                    if !isPresented { folderSheet = nil }
                }
            ),
            presenting: folderSheet
        ) { sheet in
            TextField("Folder name", text: $folderNameDraft)
            Button("Cancel", role: .cancel) {
                folderSheet = nil
            }
            Button(sheet.actionTitle) {
                commit(sheet)
            }
        } message: { sheet in
            Text(sheet.message)
        }
        .confirmationDialog(
            Text("Delete Folder?"),
            isPresented: $showingDeleteFolderConfirmation,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                deleteFolder()
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
            Button("Cancel", role: .cancel) {
                folderPendingDeletion = nil
            }
        } message: {
            Text(deleteFolderMessage)
        }
    }

    // MARK: - Columns

    private var notesColumn: some View {
        Group {
            if folderSelection == .trash {
                TrashView(selection: $selectedNoteID, searchText: searchText)
            } else if notesLayout == .gallery {
                notesGallery
            } else {
                notesList
            }
        }
        .navigationTitle(folderTitle)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(folderSelection == .trash ? "Search deleted notes" : "Search notes")
        )
        .toolbar {
            if folderSelection != .trash {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    sortMenu
                    layoutToggle
                    Button(action: createNote) {
                        Label("New note", systemImage: "square.and.pencil")
                    }
                    .accessibilityHint("Creates a note in the current folder and opens it for editing")
                }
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

    // MARK: - List layout

    private var notesList: some View {
        List(selection: $selectedNoteID) {
            if listedNotes.isEmpty {
                emptyState
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                if !pinnedListedNotes.isEmpty {
                    Section("Pinned") {
                        ForEach(pinnedListedNotes) { note in
                            noteRow(note)
                        }
                        .onDelete { offsets in
                            deleteNotes(pinnedListedNotes, at: offsets)
                        }
                    }
                }
                if !otherListedNotes.isEmpty {
                    Section {
                        ForEach(otherListedNotes) { note in
                            noteRow(note)
                        }
                        .onDelete { offsets in
                            deleteNotes(otherListedNotes, at: offsets)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }

    @ViewBuilder
    private func noteRow(_ note: Note) -> some View {
        NoteRowView(
            note: note,
            snippet: notebook.snippet(for: note),
            folderName: folderSelection == .allNotes ? notebook.folderName(for: note) : nil
        )
        .tag(note.id)
        .contextMenu {
            noteContextMenu(note)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            pinSwipeAction(note)
        }
    }

    // MARK: - Gallery layout

    private var notesGallery: some View {
        Group {
            if listedNotes.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 170), spacing: 12)],
                        spacing: 12
                    ) {
                        ForEach(listedNotes) { note in
                            Button {
                                selectedNoteID = note.id
                            } label: {
                                NoteCardView(
                                    note: note,
                                    snippet: notebook.snippet(for: note),
                                    folderName: folderSelection == .allNotes
                                        ? notebook.folderName(for: note)
                                        : nil,
                                    isSelected: selectedNoteID == note.id
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                noteContextMenu(note)
                            }
                        }
                    }
                    .padding(12)
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if searchText.isEmpty {
            ContentUnavailableView("No Notes", systemImage: "note.text")
        } else {
            ContentUnavailableView.search(text: searchText)
        }
    }

    // MARK: - Shared note actions

    @ViewBuilder
    private func noteContextMenu(_ note: Note) -> some View {
        Button {
            notebook.setPinned(!note.isPinned, for: note.id)
        } label: {
            Label(
                note.isPinned ? "Unpin Note" : "Pin Note",
                systemImage: note.isPinned ? "pin.slash" : "pin"
            )
        }
        Button(role: .destructive) {
            notebook.deleteNote(note.id)
        } label: {
            Label("Delete Note", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func pinSwipeAction(_ note: Note) -> some View {
        Button {
            notebook.setPinned(!note.isPinned, for: note.id)
        } label: {
            Label(
                note.isPinned ? "Unpin" : "Pin",
                systemImage: note.isPinned ? "pin.slash" : "pin"
            )
        }
        .tint(.orange)
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let selectedNoteID, let note = notebook.note(id: selectedNoteID) {
            if folderSelection == .trash, note.deletedAt != nil {
                DeletedNoteDetailView(note: note)
            } else {
                NoteDetailView(noteID: selectedNoteID)
                    .id(selectedNoteID)
            }
        } else {
            ContentUnavailableView(
                "Choose a Note",
                systemImage: "note.text",
                description: Text("Select a note or create a new one.")
            )
        }
    }

    // MARK: - Toolbar

    private var folderMenu: some View {
        Menu {
            Button {
                presentNewFolder()
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            Button {
                if let selectedFolder {
                    presentNewSubfolder(selectedFolder)
                }
            } label: {
                Label("New Subfolder", systemImage: "folder.badge.plus")
            }
            .disabled(selectedFolder == nil)
            Button {
                if let selectedFolder {
                    presentRenameFolder(selectedFolder)
                }
            } label: {
                Label("Rename Folder", systemImage: "pencil")
            }
            .disabled(selectedFolder == nil)
            Button(role: .destructive) {
                if let selectedFolder {
                    presentDeleteFolderConfirmation(selectedFolder)
                }
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
            .disabled(selectedFolder == nil)
        } label: {
            Label("Folder options", systemImage: "ellipsis.circle")
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Label(order.title, systemImage: order.systemImage)
                        .tag(order)
                }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
    }

    private var layoutToggle: some View {
        Button {
            notesLayout = notesLayout == .list ? .gallery : .list
        } label: {
            Label(
                notesLayout == .list ? "Show Gallery" : "Show List",
                systemImage: notesLayout == .list ? "square.grid.2x2" : "list.bullet"
            )
        }
    }

    // MARK: - Derived state

    private var listedNotes: [Note] {
        switch folderSelection {
        case .allNotes:
            return notebook.search(searchText, in: nil, sortedBy: sortOrder)
        case .folder(let id):
            return notebook.search(searchText, in: id, sortedBy: sortOrder)
        case .trash:
            return notebook.trashedNotes(matching: searchText)
        }
    }

    private var pinnedListedNotes: [Note] {
        listedNotes.filter(\.isPinned)
    }

    private var otherListedNotes: [Note] {
        listedNotes.filter { !$0.isPinned }
    }

    private var folderTitle: String {
        switch folderSelection {
        case .allNotes:
            return "All Notes"
        case .folder(let id):
            return notebook.folders.first { $0.id == id }?.name ?? "Notes"
        case .trash:
            return "Recently Deleted"
        }
    }

    private var selectedFolder: NoteFolder? {
        guard case .folder(let id) = folderSelection else { return nil }
        return notebook.folders.first { $0.id == id }
    }

    private var deleteFolderMessage: String {
        guard let folder = folderPendingDeletion else { return "" }
        if let parentID = folder.parentID {
            return "The folder and its subfolders are removed and their notes move to “\(notebook.folderPath(parentID))”."
        }
        return "The folder and its subfolders are removed and their notes move to All Notes."
    }

    // MARK: - Actions

    private func createNote() {
        let folderID: UUID?
        if case .folder(let id) = folderSelection {
            folderID = id
        } else {
            folderID = nil
        }

        let id = notebook.createNote(in: folderID)
        if folderSelection == .trash {
            folderSelection = .allNotes
        }
        searchText = ""
        selectedNoteID = id
    }

    private func deleteNotes(_ notes: [Note], at offsets: IndexSet) {
        let ids = offsets.map { notes[$0].id }
        for id in ids {
            notebook.deleteNote(id)
        }
    }

    private func presentNewFolder() {
        folderNameDraft = ""
        folderSheet = .newFolder
    }

    private func presentNewSubfolder(_ parent: NoteFolder) {
        folderNameDraft = ""
        folderSheet = .newSubfolder(parent)
    }

    private func presentRenameFolder(_ folder: NoteFolder) {
        folderNameDraft = folder.name
        folderSheet = .renameFolder(folder)
    }

    private func presentDeleteFolderConfirmation(_ folder: NoteFolder) {
        folderPendingDeletion = folder
        showingDeleteFolderConfirmation = true
    }

    private func commit(_ sheet: FolderSheet) {
        switch sheet {
        case .newFolder:
            if let id = notebook.createFolder(named: folderNameDraft) {
                folderSelection = .folder(id)
            }
        case .newSubfolder(let parent):
            if let id = notebook.createFolder(named: folderNameDraft, in: parent.id) {
                folderSelection = .folder(id)
            }
        case .renameFolder(let folder):
            notebook.renameFolder(folder.id, to: folderNameDraft)
        }
        folderNameDraft = ""
        folderSheet = nil
    }

    private func deleteFolder() {
        guard let folder = folderPendingDeletion else { return }
        notebook.deleteFolder(folder.id)
        if case .folder(let selectedID) = folderSelection,
           notebook.folders.contains(where: { $0.id == selectedID }) == false {
            folderSelection = .allNotes
        }
        folderPendingDeletion = nil
    }
}

// MARK: - Sort and layout options

private extension SortOrder {
    var title: String {
        switch self {
        case .dateEdited: return "Date Edited"
        case .dateCreated: return "Date Created"
        case .titleAscending: return "Title (A–Z)"
        case .titleDescending: return "Title (Z–A)"
        }
    }

    var systemImage: String {
        switch self {
        case .dateEdited: return "clock"
        case .dateCreated: return "calendar"
        case .titleAscending: return "arrow.up"
        case .titleDescending: return "arrow.down"
        }
    }
}

private enum NotesLayout: String {
    case list
    case gallery
}

// MARK: - Folder sheet

private enum FolderSheet: Identifiable {
    case newFolder
    case newSubfolder(NoteFolder)
    case renameFolder(NoteFolder)

    var id: String {
        switch self {
        case .newFolder:
            return "new-folder"
        case .newSubfolder(let parent):
            return "new-subfolder-\(parent.id.uuidString)"
        case .renameFolder(let folder):
            return folder.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .newFolder:
            return "New Folder"
        case .newSubfolder:
            return "New Subfolder"
        case .renameFolder:
            return "Rename Folder"
        }
    }

    var message: String {
        switch self {
        case .newFolder:
            return "Enter a name for the new folder."
        case .newSubfolder:
            return "Enter a name for the new subfolder."
        case .renameFolder:
            return "Enter a new name for this folder."
        }
    }

    var actionTitle: String {
        switch self {
        case .newFolder, .newSubfolder:
            return "Create"
        case .renameFolder:
            return "Rename"
        }
    }
}

// MARK: - Gallery card

/// One note in the gallery grid: title, preview, tags, date and pin state.
/// Tapping the card selects the note; the parent provides the button action.
private struct NoteCardView: View {
    let note: Note
    let snippet: String
    var folderName: String?
    let isSelected: Bool

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(displayTitle)
                    .font(.headline.weight(.bold))
                    .lineLimit(2)
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
                Spacer(minLength: 0)
            }

            if !snippet.isEmpty {
                Text(snippet)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Spacer(minLength: 0)

            if let folderName {
                Label(folderName, systemImage: "folder")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }

            if !note.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(note.tags.prefix(2).enumerated()), id: \.offset) { _, tag in
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(Color.accentColor)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                    if note.tags.count > 2 {
                        Text("+\(note.tags.count - 2)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Text(NoteDateText.listDate(for: note.updatedAt))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Deleted note preview

/// A read-only view of a note in the trash. Editing is reserved for notes
/// that have been restored, so this deliberately does not reuse the editor.
private struct DeletedNoteDetailView: View {
    let note: Note

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? "New Note"
                     : note.title)
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))

                if let deletedAt = note.deletedAt {
                    Label(NoteDateText.trashDate(for: deletedAt), systemImage: "trash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if !note.body.isEmpty {
                    Text(note.body)
                        .font(.system(.body, design: .serif))
                        .lineSpacing(5)
                }

                if !note.checklist.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(note.checklist) { item in
                            Label {
                                Text(item.text.isEmpty ? "Checklist item" : item.text)
                                    .strikethrough(item.isChecked)
                            } icon: {
                                Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                            }
                            .foregroundStyle(item.isChecked ? Color.secondary : Color.primary)
                        }
                    }
                }

                if !note.attachments.isEmpty {
                    Label(
                        "\(note.attachments.count) attachment\(note.attachments.count == 1 ? "" : "s")",
                        systemImage: "paperclip"
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }

                if note.drawingData != nil {
                    Label("Sketch", systemImage: "scribble")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Deleted Note")
        .navigationBarTitleDisplayMode(.inline)
    }
}
