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
    @State private var folderSelection: FolderSelection
    @State private var selectedNoteID: UUID?
    @State private var searchText = ""
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// Lets a demo/preview pin the layout without overwriting the person's
    /// real layout preference in UserDefaults.
    @State private var layoutOverride: NotesLayout?
    /// Keychain reads are cached here: the list only needs to know which
    /// notes are locked, and re-reading every lock on each render would be
    /// needlessly expensive.
    @State private var lockController = NoteLockController()
    /// Shared with the editor so locking or unlocking a note updates the list
    /// immediately instead of leaving a stale preview behind.
    @State private var lockRegistry = LockedNoteRegistry()

    @AppStorage("notesSortOrder") private var sortOrder: SortOrder = .dateEdited
    @AppStorage("notesLayout") private var storedLayout: NotesLayout = .list

    @State private var folderSheet: FolderSheet?
    @State private var folderNameDraft = ""
    @State private var folderPendingDeletion: NoteFolder?
    @State private var showingDeleteFolderConfirmation = false

    init(
        initialSelection: FolderSelection = .allNotes,
        initialNoteID: UUID? = nil,
        initialLayout: NotesLayout? = nil
    ) {
        _folderSelection = State(initialValue: initialSelection)
        _selectedNoteID = State(initialValue: initialNoteID)
        _layoutOverride = State(initialValue: initialLayout)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            FolderSidebarView(
                selection: $folderSelection,
                onNewSubfolder: presentNewSubfolder,
                onRenameFolder: presentRenameFolder,
                onDeleteFolder: presentDeleteFolderConfirmation
            )
            .navigationTitle("Folders")
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        presentNewFolder()
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                    folderMenu
                }
            }
        } content: {
            notesColumn
                .navigationSplitViewColumnWidth(min: 300, ideal: 340)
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
            refreshLockedNoteIDs()
        }
        .onChange(of: selectedNoteID) { _, _ in
            refreshLockedNoteIDs()
        }
        .task {
            refreshLockedNoteIDs()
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
        VStack(spacing: 0) {
            notesHeader
            notesContent
        }
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .bottomTrailing) {
            if folderSelection != .trash {
                composeButton
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let error = notebook.persistenceError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if folderSelection != .trash {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    layoutToggle
                    sortMenu
                    moreMenu
                }
            }
        }
    }

    @ViewBuilder
    private var notesContent: some View {
        if folderSelection == .trash {
            TrashView(selection: $selectedNoteID, searchText: searchText)
        } else if notesLayout == .gallery {
            notesGallery
        } else {
            notesList
        }
    }

    private var notesHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(folderTitle)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(noteCountText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            searchField
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(
            folderSelection != .trash && notesLayout == .gallery
                ? Color(uiColor: .systemGroupedBackground)
                : Color(uiColor: .systemBackground)
        )
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField(
                folderSelection == .trash ? "Search deleted notes" : "Search notes",
                text: $searchText
            )
            .textFieldStyle(.plain)
            .font(.subheadline)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemFill))
        )
    }

    // MARK: - List layout

    @ViewBuilder
    private var notesList: some View {
        if listedNotes.isEmpty {
            notesEmptyState
        } else {
            List(selection: $selectedNoteID) {
                if !pinnedListedNotes.isEmpty {
                    Section {
                        ForEach(pinnedListedNotes) { note in
                            noteRow(note)
                        }
                        .onDelete { offsets in
                            deleteNotes(pinnedListedNotes, at: offsets)
                        }
                    } header: {
                        pinnedHeader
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
                    } header: {
                        unpinnedHeader
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemBackground))
        }
    }

    private var pinnedHeader: some View {
        Text("Pinned")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
    }

    private var unpinnedHeader: some View {
        Text("Notes")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
    }

    /// Caches which notes have a lock so rows can hide their preview without
    /// touching the Keychain on every render.
    private func refreshLockedNoteIDs() {
        for note in notebook.notes {
            lockRegistry.refresh(note.id, isLocked: lockController.isLocked(note.id))
        }
    }

    @ViewBuilder
    private func noteRow(_ note: Note) -> some View {
        NoteRowView(
            note: note,
            snippet: notebook.snippet(for: note),
            folderName: folderSelection == .allNotes ? notebook.folderName(for: note) : nil,
            isLocked: !lockRegistry.canShowContent(note.id)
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
                notesEmptyState
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [
                            GridItem(
                                .adaptive(minimum: 160, maximum: 340),
                                spacing: 12,
                                alignment: .top
                            )
                        ],
                        alignment: .leading,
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
                                    isSelected: selectedNoteID == note.id,
                                    isLocked: !lockRegistry.canShowContent(note.id)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                noteContextMenu(note)
                            }
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 76)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
    }

    @ViewBuilder
    private var notesEmptyState: some View {
        if searchText.isEmpty {
            NotesEmptyState(
                title: "No Notes",
                systemImage: "note.text"
            )
        } else {
            NotesEmptyState(
                title: "No Results",
                systemImage: "magnifyingglass",
                message: "No notes match “\(searchText)”."
            )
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
                DeletedNoteDetailView(
                    note: note,
                    isLocked: !lockRegistry.canShowContent(note.id)
                )
            } else {
                NoteDetailView(noteID: selectedNoteID, lockRegistry: lockRegistry)
                    .id(selectedNoteID)
            }
        } else {
            NotesEmptyState(
                title: "Choose a Note",
                systemImage: "note.text",
                message: "Select a note or create a new one."
            )
        }
    }

    // MARK: - Toolbar

    private var composeButton: some View {
        Button(action: createNote) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Color.accentColor))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .accessibilityLabel("New Note")
        .accessibilityHint("Creates a note in the current folder and opens it for editing")
        .padding(.trailing, 18)
        .padding(.bottom, 18)
    }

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
            setLayout(notesLayout == .list ? .gallery : .list)
        } label: {
            Label(
                notesLayout == .list ? "Show Gallery" : "Show List",
                systemImage: notesLayout == .list ? "square.grid.2x2" : "list.bullet"
            )
        }
    }

    private var moreMenu: some View {
        Menu {
            Picker("Sort By", selection: $sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Label(order.title, systemImage: order.systemImage)
                        .tag(order)
                }
            }
            Button {
                setLayout(notesLayout == .list ? .gallery : .list)
            } label: {
                Label(
                    notesLayout == .list ? "Show as Gallery" : "Show as List",
                    systemImage: notesLayout == .list ? "square.grid.2x2" : "list.bullet"
                )
            }
            Divider()
            Button {
                presentNewFolder()
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
    }

    // MARK: - Derived state

    private var notesLayout: NotesLayout {
        layoutOverride ?? storedLayout
    }

    private var listedNotes: [Note] {
        let notes: [Note]
        switch folderSelection {
        case .allNotes:
            notes = notebook.search(searchText, in: nil, sortedBy: sortOrder)
        case .folder(let id):
            notes = notebook.search(searchText, in: id, sortedBy: sortOrder)
        case .trash:
            notes = notebook.trashedNotes(matching: searchText)
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return notes }
        // A locked note may match on its hidden body or tags. Only surface it
        // in search results when the visible title itself matches.
        return notes.filter { note in
            lockRegistry.canShowContent(note.id)
                || note.title.localizedCaseInsensitiveContains(query)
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

    private var noteCountText: String {
        let count = listedNotes.count
        return "\(count) Note\(count == 1 ? "" : "s")"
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

    private func setLayout(_ layout: NotesLayout) {
        if layoutOverride != nil {
            layoutOverride = layout
        } else {
            storedLayout = layout
        }
    }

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

enum NotesLayout: String {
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
    var isLocked: Bool = false

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Text(displayTitle)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
            }

            if isLocked {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                    Text("Locked Note")
                        .font(.subheadline)
                }
                .foregroundStyle(.secondary)
            } else if !snippet.isEmpty {
                Text(snippet)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Spacer(minLength: 6)

            if let folderName {
                Text(folderName)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }

            if !isLocked && !note.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(note.tags.prefix(2).enumerated()), id: \.offset) { _, tag in
                        Text("#\(tag)")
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
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.05),
                    lineWidth: isSelected ? 2 : 1
                )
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
    var isLocked: Bool = false
    @Environment(NotebookStore.self) private var notebook
    @State private var confirmingPermanentDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? "New Note"
                     : note.title)
                    .font(.system(size: 24, weight: .bold))

                if let deletedAt = note.deletedAt {
                    Label(NoteDateText.trashDate(for: deletedAt), systemImage: "trash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if isLocked {
                    Label("Locked Note", systemImage: "lock.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    if !note.body.isEmpty {
                        Text(note.body)
                            .font(.body)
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
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    notebook.restoreNote(note.id)
                } label: {
                    Label("Recover", systemImage: "arrow.uturn.backward")
                }
                Button(role: .destructive) {
                    confirmingPermanentDelete = true
                } label: {
                    Label("Delete Now", systemImage: "trash.slash")
                }
            }
        }
        .confirmationDialog(
            "Delete this note permanently?",
            isPresented: $confirmingPermanentDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Note", role: .destructive) {
                notebook.permanentlyDeleteNote(note.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }
}
