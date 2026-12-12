import SwiftUI

/// The full note editor: title, rich text, checklist, attachments, tags, ink,
/// sharing, pinning, folder moves, and deletion. Every edit is written
/// straight through the notebook store, which persists it.
struct NoteDetailView: View {
    @Environment(NotebookStore.self) private var notebook
    let noteID: UUID

    @State private var controller = RichTextEditorController()
    @State private var showsChecklist = false
    @State private var showsTags = false
    @State private var showsAttachments = false
    @State private var showsShareSheet = false
    @State private var showsNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var confirmsDeletion = false
    @State private var attachmentRequest: AttachmentInsertionRequest?
    @FocusState private var titleFocused: Bool

    init(noteID: UUID) {
        self.noteID = noteID
    }

    private var note: Note? {
        notebook.note(id: noteID)
    }

    var body: some View {
        Group {
            if let note {
                if note.deletedAt != nil {
                    deletedState
                } else {
                    editor(for: note)
                }
            } else {
                ContentUnavailableView(
                    "Note unavailable",
                    systemImage: "note.text",
                    description: Text("This note could not be found.")
                )
            }
        }
        .toolbar { toolbarContent }
        .sheet(isPresented: $showsShareSheet) {
            NoteShareSheet(noteID: noteID)
        }
        .alert("New folder", isPresented: $showsNewFolderAlert) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                let name = newFolderName
                newFolderName = ""
                if let folderID = notebook.createFolder(named: name) {
                    notebook.moveNote(noteID, to: folderID)
                }
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        } message: {
            Text("The folder is created and this note is moved into it.")
        }
        .confirmationDialog(
            "Delete this note?",
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            Button("Delete note", role: .destructive) { notebook.deleteNote(noteID) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The note moves to the trash and can be restored later.")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if let note {
                Text(note.updatedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(
                        "Last edited \(note.updatedAt.formatted(date: .long, time: .shortened))"
                    )
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let note {
                if note.deletedAt == nil {
                    Button {
                        notebook.setPinned(!note.isPinned, for: noteID)
                    } label: {
                        Label(
                            note.isPinned ? "Unpin note" : "Pin note",
                            systemImage: note.isPinned ? "pin.fill" : "pin"
                        )
                    }

                    Button {
                        showsShareSheet = true
                    } label: {
                        Label("Share note", systemImage: "square.and.arrow.up")
                    }

                    Menu {
                        noteMenu(for: note)
                    } label: {
                        Label("Note options", systemImage: "ellipsis.circle")
                    }
                } else {
                    Button {
                        notebook.restoreNote(noteID)
                    } label: {
                        Label("Restore note", systemImage: "arrow.uturn.backward")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func noteMenu(for note: Note) -> some View {
        Menu {
            Button {
                notebook.moveNote(noteID, to: nil)
            } label: {
                if note.folderID == nil {
                    Label("Notes", systemImage: "checkmark")
                } else {
                    Text("Notes")
                }
            }
            ForEach(notebook.folders) { folder in
                Button {
                    notebook.moveNote(noteID, to: folder.id)
                } label: {
                    if note.folderID == folder.id {
                        Label(folder.name, systemImage: "checkmark")
                    } else {
                        Text(folder.name)
                    }
                }
            }
            Button("New folder…", systemImage: "folder.badge.plus") {
                showsNewFolderAlert = true
            }
        } label: {
            Label("Move to folder", systemImage: "folder")
        }

        Button("Tags", systemImage: "tag") { showsTags.toggle() }
        Button("Checklist", systemImage: "checklist") { toggleChecklist() }
        Button("Attachment", systemImage: "paperclip") { showsAttachments.toggle() }
        Divider()
        Button("Delete note", systemImage: "trash", role: .destructive) {
            confirmsDeletion = true
        }
    }

    // MARK: - Editor

    private func editor(for note: Note) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                TextField("Untitled note", text: titleBinding)
                    .font(.system(.largeTitle, design: .serif).weight(.bold))
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .submitLabel(.next)
                    .onSubmit { controller.focus() }
                    .accessibilityLabel("Note title")

                if !note.tags.isEmpty {
                    tagStrip(note.tags)
                }

                ZStack(alignment: .topLeading) {
                    RichTextEditor(
                        noteID: noteID,
                        richTextData: note.richTextData,
                        plainText: note.body,
                        controller: controller
                    ) { attributed, data in
                        notebook.updateRichText(data, plainText: attributed.string, for: noteID)
                    }

                    if note.body.isEmpty {
                        Text("Note text")
                            .foregroundStyle(.tertiary)
                            .padding(.top, 12)
                            .padding(.leading, 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }

                if showsTags {
                    TagsEditorView(noteID: noteID)
                }

                if showsChecklist {
                    ChecklistEditorView(noteID: noteID)
                }

                if showsAttachments {
                    AttachmentGridView(noteID: noteID, insertionRequest: $attachmentRequest)
                }

                InkCanvas(noteID: noteID, drawingData: note.drawingData) { id, data in
                    notebook.updateDrawing(data, for: id)
                }
            }
            .frame(maxWidth: 840, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 44)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(note.title.isEmpty ? "Untitled note" : note.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { formattingBar }
        .onAppear { syncSections(with: note) }
        .onChange(of: noteID) { _, _ in
            if let note = notebook.note(id: noteID) {
                syncSections(with: note)
            }
        }
    }

    private func syncSections(with note: Note) {
        showsChecklist = !note.checklist.isEmpty
        showsAttachments = !note.attachments.isEmpty
        showsTags = false
        attachmentRequest = nil
    }

    private var formattingBar: some View {
        FormattingToolbar(
            controller: controller,
            isChecklistActive: showsChecklist,
            isTagsActive: showsTags,
            onToggleChecklist: { toggleChecklist() },
            onInsertAttachment: { request in
                showsAttachments = true
                attachmentRequest = request
            },
            onShowTags: { showsTags.toggle() }
        )
    }

    private func toggleChecklist() {
        showsChecklist.toggle()
        if showsChecklist, notebook.note(id: noteID)?.checklist.isEmpty == true {
            notebook.addChecklistItem(to: noteID)
        }
    }

    // MARK: - Small pieces

    private var titleBinding: Binding<String> {
        Binding(
            get: { notebook.note(id: noteID)?.title ?? "" },
            set: { notebook.updateTitle($0, for: noteID) }
        )
    }

    private func tagStrip(_ tags: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    Button {
                        showsTags = true
                    } label: {
                        Text("#\(tag)")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit tag \(tag)")
                }
            }
        }
        .accessibilityLabel("Tags")
    }

    private var deletedState: some View {
        ContentUnavailableView {
            Label("Note deleted", systemImage: "trash")
        } description: {
            Text("This note is in the trash and can be restored.")
        } actions: {
            Button("Restore note") { notebook.restoreNote(noteID) }
                .buttonStyle(.borderedProminent)
            Button("Delete permanently", role: .destructive) {
                notebook.permanentlyDeleteNote(noteID)
            }
        }
    }
}

/// A rounded card used by the optional editor sections.
struct NoteSectionCard<Content: View>: View {
    let title: String
    let systemImage: String
    let content: Content

    init(title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }
}
