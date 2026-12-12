import SwiftUI
import UIKit

/// The full note editor: title, rich text, checklist, attachments, tags, ink,
/// sharing, pinning, folder moves, scanning, markup, locking, and deletion.
/// Every edit is written straight through the notebook store, which persists
/// it.
struct NoteDetailView: View {
    @Environment(NotebookStore.self) private var notebook
    let noteID: UUID

    @State private var controller = RichTextEditorController()
    @State private var showsChecklist = false
    @State private var showsTags = false
    @State private var showsAttachments = false
    @State private var activeSheet: EditorSheet?
    @State private var activeAlert: EditorAlert?
    @State private var showsScanner = false
    @State private var newFolderName = ""
    @State private var confirmsDeletion = false
    @State private var attachmentRequest: AttachmentInsertionRequest?
    @State private var lockController: NoteLockController
    @State private var lockRegistry: LockedNoteRegistry
    @FocusState private var titleFocused: Bool

    init(noteID: UUID) {
        self.noteID = noteID
        // Seed the observable registry before the first body evaluation so a
        // locked note never flashes its contents.
        let lockController = NoteLockController()
        let lockRegistry = LockedNoteRegistry()
        lockRegistry.refresh(noteID, isLocked: lockController.isLocked(noteID))
        _lockController = State(initialValue: lockController)
        _lockRegistry = State(initialValue: lockRegistry)
    }

    private var note: Note? {
        notebook.note(id: noteID)
    }

    var body: some View {
        Group {
            if let note {
                if note.deletedAt != nil {
                    deletedState
                } else if !lockRegistry.canShowContent(noteID) {
                    lockedState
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
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .share:
                NoteShareSheet(noteID: noteID)
            case .lock(let mode):
                LockNoteView(
                    noteID: noteID,
                    mode: mode,
                    controller: lockController,
                    registry: lockRegistry
                )
            case .markup(let attachment):
                MarkupView(noteID: noteID, attachment: attachment)
            }
        }
        .fullScreenCover(isPresented: $showsScanner) {
            DocumentScannerView(
                onCompletion: { pages in
                    showsScanner = false
                    saveScannedPages(pages)
                },
                onCancel: { showsScanner = false },
                onFailure: { error in
                    showsScanner = false
                    activeAlert = .scanFailed(error.localizedDescription)
                }
            )
            .ignoresSafeArea()
        }
        .alert(
            alertTitle,
            isPresented: Binding(
                get: { activeAlert != nil },
                set: { if !$0 { activeAlert = nil } }
            ),
            presenting: activeAlert
        ) { alert in
            switch alert {
            case .newFolder:
                TextField("Folder name", text: $newFolderName)
                Button("Create") {
                    let name = newFolderName
                    newFolderName = ""
                    if let folderID = notebook.createFolder(named: name) {
                        notebook.moveNote(noteID, to: folderID)
                    }
                }
                Button("Cancel", role: .cancel) { newFolderName = "" }
            case .scanFailed:
                Button("OK", role: .cancel) {}
            }
        } message: { alert in
            switch alert {
            case .newFolder:
                Text("The folder is created and this note is moved into it.")
            case .scanFailed(let message):
                Text(message)
            }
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
        .onAppear { syncLockState() }
        .onChange(of: noteID) { _, _ in syncLockState() }
    }

    private var alertTitle: String {
        switch activeAlert {
        case .newFolder:
            return "New folder"
        case .scanFailed:
            return "Scan failed"
        case nil:
            return ""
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
                    if lockRegistry.canShowContent(noteID) {
                        Button {
                            notebook.setPinned(!note.isPinned, for: noteID)
                        } label: {
                            Label(
                                note.isPinned ? "Unpin note" : "Pin note",
                                systemImage: note.isPinned ? "pin.fill" : "pin"
                            )
                        }

                        Button {
                            activeSheet = .share
                        } label: {
                            Label("Share note", systemImage: "square.and.arrow.up")
                        }
                    }

                    Menu {
                        lockMenuItems
                    } label: {
                        Label("Lock options", systemImage: lockSymbol)
                    }

                    if lockRegistry.canShowContent(noteID) {
                        Menu {
                            noteMenu(for: note)
                        } label: {
                            Label("Note options", systemImage: "ellipsis.circle")
                        }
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
                activeAlert = .newFolder
            }
        } label: {
            Label("Move to folder", systemImage: "folder")
        }

        Button("Tags", systemImage: "tag") { showsTags.toggle() }
        Button("Checklist", systemImage: "checklist") { toggleChecklist() }
        Button("Attachment", systemImage: "paperclip") { showsAttachments.toggle() }
        Button("Scan Document", systemImage: "doc.viewfinder") {
            showsScanner = true
        }
        .disabled(!DocumentScannerView.isSupported)
        if !markupAttachments.isEmpty {
            Menu {
                ForEach(markupAttachments) { attachment in
                    Button(attachment.filename) {
                        activeSheet = .markup(attachment)
                    }
                }
            } label: {
                Label("Markup attachment", systemImage: "pencil.tip.crop.circle")
            }
        }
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

    // MARK: - Locking, scanning, and markup

    private var lockSymbol: String {
        if lockRegistry.isLocked(noteID) {
            return lockRegistry.isUnlocked(noteID) ? "lock.open" : "lock.fill"
        }
        return "lock"
    }

    @ViewBuilder
    private var lockMenuItems: some View {
        if lockRegistry.isLocked(noteID) {
            if lockRegistry.isUnlocked(noteID) {
                Button("Lock Now", systemImage: "lock.fill") {
                    lockRegistry.lockNow(noteID)
                }
            } else {
                Button("Unlock Note", systemImage: "lock.open") {
                    presentLockSheet(.unlock)
                }
            }
            Button("Change Passcode", systemImage: "key") {
                presentLockSheet(.changePasscode)
            }
            Button("Remove Lock", systemImage: "lock.slash", role: .destructive) {
                presentLockSheet(.removePasscode)
            }
        } else {
            Button("Lock Note", systemImage: "lock") {
                presentLockSheet(.setPasscode)
            }
        }
    }

    private func presentLockSheet(_ mode: LockNoteView.Mode) {
        activeSheet = .lock(mode)
    }

    private func syncLockState() {
        lockRegistry.refresh(noteID, isLocked: lockController.isLocked(noteID))
    }

    private var markupAttachments: [NoteAttachment] {
        notebook.note(id: noteID)?.attachments.filter { MarkupView.supports($0) } ?? []
    }

    @MainActor
    private func saveScannedPages(_ pages: [UIImage]) {
        guard !pages.isEmpty else { return }
        for (index, page) in pages.enumerated() {
            guard let data = page.jpegData(compressionQuality: 0.85) else { continue }
            notebook.addAttachment(
                data: data,
                filename: "Scan-\(index + 1)-\(UUID().uuidString.prefix(6)).jpg",
                typeIdentifier: "public.jpeg",
                to: noteID
            )
        }
        showsAttachments = true
    }

    private var lockedState: some View {
        ContentUnavailableView {
            Label("Locked Note", systemImage: "lock.fill")
        } description: {
            Text("This note is locked. Unlock it to view or edit its contents.")
        } actions: {
            Button("Unlock") { presentLockSheet(.unlock) }
                .buttonStyle(.borderedProminent)
        }
        .navigationTitle("Locked Note")
        .navigationBarTitleDisplayMode(.inline)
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

// MARK: - Presentation state

private enum EditorSheet: Identifiable {
    case share
    case lock(LockNoteView.Mode)
    case markup(NoteAttachment)

    var id: String {
        switch self {
        case .share:
            return "share"
        case .lock(let mode):
            return "lock-\(mode)"
        case .markup(let attachment):
            return "markup-\(attachment.id.uuidString)"
        }
    }
}

private enum EditorAlert: Identifiable {
    case newFolder
    case scanFailed(String)

    var id: String {
        switch self {
        case .newFolder:
            return "new-folder"
        case .scanFailed(let message):
            return "scan-failed-\(message)"
        }
    }
}
