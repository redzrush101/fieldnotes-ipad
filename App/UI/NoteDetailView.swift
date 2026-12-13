import SwiftUI
import UIKit

/// The full note editor: title, rich text, checklist, attachments, tags, ink,
/// sharing, pinning, folder moves, scanning, markup, locking, and deletion.
/// Every edit is written straight through the notebook store, which persists
/// it.
struct NoteDetailView: View {
    @Environment(NotebookStore.self) private var notebook
    let noteID: UUID
    /// Shared with the list so lock changes are visible everywhere. Passing it
    /// explicitly keeps `init` free of Keychain reads, which would otherwise
    /// run on every parent body evaluation.
    let lockRegistry: LockedNoteRegistry

    @State private var controller = RichTextEditorController()
    @State private var showsChecklist = false
    @State private var showsTags = false
    @State private var showsAttachments = false
    @State private var activeSheet: EditorSheet?
    @State private var activeAlert: EditorAlert?
    @State private var showsScanner = false
    @State private var newFolderName = ""
    @State private var confirmsDeletion = false
    @State private var confirmsPermanentDeletion = false
    @State private var attachmentRequest: AttachmentInsertionRequest?
    @State private var lockController: NoteLockController
    /// The lock state read synchronously at init, so the very first render is
    /// already gated before the shared registry has been refreshed.
    @State private var isInitiallyLocked: Bool
    @FocusState private var titleFocused: Bool

    init(noteID: UUID, lockRegistry: LockedNoteRegistry) {
        self.noteID = noteID
        self.lockRegistry = lockRegistry
        let lockController = NoteLockController()
        _lockController = State(initialValue: lockController)
        // The registry is in-memory and already resolved for notes the list
        // has seen. Unknown notes fail closed until syncLockState runs.
        _isInitiallyLocked = State(
            initialValue: lockRegistry.hasState(noteID)
                ? lockRegistry.isLocked(noteID)
                : true
        )
    }

    /// Content is visible when the shared registry says it was unlocked in
    /// this session, when the registry has resolved the note and found no
    /// lock, or, before resolution, when the note was not locked at init.
    private var canShowContent: Bool {
        if lockRegistry.isUnlocked(noteID) { return true }
        if lockRegistry.hasState(noteID) { return !lockRegistry.isLocked(noteID) }
        return !isInitiallyLocked
    }

    private var note: Note? {
        notebook.note(id: noteID)
    }

    var body: some View {
        Group {
            if let note {
                if note.deletedAt != nil {
                    deletedState
                } else if !canShowContent {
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
            case .audio:
                AudioRecorderView(onFinish: saveAudioRecording)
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
            case .audioFailed:
                Button("OK", role: .cancel) {}
            }
        } message: { alert in
            switch alert {
            case .newFolder:
                Text("The folder is created and this note is moved into it.")
            case .scanFailed(let message):
                Text(message)
            case .audioFailed(let message):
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
        case .audioFailed:
            return "Recording failed"
        case nil:
            return ""
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Notes on iPad shows only the share button and the "..." menu in the
        // detail column; the split view owns the back/list navigation.
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let note {
                if note.deletedAt == nil {
                    if canShowContent {
                        Button {
                            activeSheet = .share
                        } label: {
                            Label("Share note", systemImage: "square.and.arrow.up")
                        }
                    }

                    Menu {
                        if canShowContent {
                            noteMenu(for: note)
                        } else {
                            lockMenuItems
                        }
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
        Button {
            notebook.setPinned(!note.isPinned, for: noteID)
        } label: {
            Label(
                note.isPinned ? "Unpin note" : "Pin note",
                systemImage: note.isPinned ? "pin.slash" : "pin"
            )
        }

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

        Divider()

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

        Menu {
            lockMenuItems
        } label: {
            Label("Lock", systemImage: lockSymbol)
        }

        Divider()
        Button("Delete note", systemImage: "trash", role: .destructive) {
            confirmsDeletion = true
        }
    }

    // MARK: - Editor

    private func editor(for note: Note) -> some View {
        // One continuous surface: bold title line, gray edited line, then the
        // body and the inline sections. No card chrome, no navigation title.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TextField("Untitled note", text: titleBinding)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.primary)
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .submitLabel(.next)
                    .onSubmit { controller.focus() }
                    .accessibilityLabel("Note title")

                Text(editedCaption(for: note.updatedAt))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                    .padding(.bottom, 6)
                    .accessibilityLabel(
                        "Edited \(note.updatedAt.formatted(date: .long, time: .shortened))"
                    )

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
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }

                if !note.tags.isEmpty {
                    inlineDivider
                    tagStrip(note.tags)
                }

                if showsTags {
                    inlineDivider
                    TagsEditorView(noteID: noteID)
                }

                if showsChecklist {
                    inlineDivider
                    ChecklistEditorView(noteID: noteID)
                        .tint(Color(uiColor: .systemYellow))
                }

                if showsAttachments {
                    inlineDivider
                    AttachmentGridView(noteID: noteID, insertionRequest: $attachmentRequest)
                }

                inlineDivider
                InkCanvas(noteID: noteID, drawingData: note.drawingData) { id, data in
                    notebook.updateDrawing(data, for: id)
                }
            }
            .frame(maxWidth: 840, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(uiColor: .systemBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) { formattingBar }
        .onAppear { syncSections(with: note) }
        .onChange(of: noteID) { _, _ in
            if let note = notebook.note(id: noteID) {
                syncSections(with: note)
            }
        }
    }

    /// The small gray "Edited …" line under the title. Notes uses "just now"
    /// for very recent edits and relative dates for older ones.
    private func editedCaption(for date: Date) -> String {
        let elapsed = Date.now.timeIntervalSince(date)
        if elapsed < 60 {
            return "Edited just now"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "Edited \(formatter.localizedString(for: date, relativeTo: .now))"
    }

    private var inlineDivider: some View {
        Divider()
            .padding(.vertical, 14)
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
            onShowTags: { showsTags.toggle() },
            onScanDocument: scanDocumentAction,
            onRecordAudio: { activeSheet = .audio },
            markupAttachments: markupAttachments,
            onOpenMarkup: { attachment in
                activeSheet = .markup(attachment)
            }
        )
    }

    private var scanDocumentAction: (() -> Void)? {
        guard DocumentScannerView.isSupported else { return nil }
        return { showsScanner = true }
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
            HStack(spacing: 14) {
                ForEach(tags, id: \.self) { tag in
                    Button {
                        showsTags = true
                    } label: {
                        Text("#\(tag)")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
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

    /// Saves a finished recording as a note attachment and removes the
    /// temporary file the recorder produced.
    private func saveAudioRecording(_ result: AudioRecordingResult) {
        defer { try? FileManager.default.removeItem(at: result.url) }
        do {
            let data = try Data(contentsOf: result.url)
            let stamp = Date().formatted(
                .dateTime.year().month().day().hour().minute().second()
            )
            notebook.addAttachment(
                data: data,
                filename: "Recording \(stamp).m4a",
                typeIdentifier: "public.mpeg-4-audio",
                to: noteID
            )
            if let error = notebook.persistenceError {
                activeAlert = .audioFailed(error)
            } else {
                showsAttachments = true
            }
        } catch {
            activeAlert = .audioFailed(error.localizedDescription)
        }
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
                confirmsPermanentDeletion = true
            }
        }
        .confirmationDialog(
            "Delete this note permanently?",
            isPresented: $confirmsPermanentDeletion,
            titleVisibility: .visible
        ) {
            Button("Delete Note", role: .destructive) {
                notebook.permanentlyDeleteNote(noteID)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }
}

/// A borderless section used by the optional editor sections. Notes places
/// checklists, tags, and attachments inline under the body, separated only by
/// thin dividers, so this deliberately has no card or background chrome.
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
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

// MARK: - Presentation state

private enum EditorSheet: Identifiable {
    case share
    case lock(LockNoteView.Mode)
    case markup(NoteAttachment)
    case audio

    var id: String {
        switch self {
        case .share:
            return "share"
        case .lock(let mode):
            return "lock-\(mode)"
        case .markup(let attachment):
            return "markup-\(attachment.id.uuidString)"
        case .audio:
            return "audio"
        }
    }
}

private enum EditorAlert: Identifiable {
    case newFolder
    case scanFailed(String)
    case audioFailed(String)

    var id: String {
        switch self {
        case .newFolder:
            return "new-folder"
        case .scanFailed(let message):
            return "scan-failed-\(message)"
        case .audioFailed(let message):
            return "audio-failed-\(message)"
        }
    }
}
