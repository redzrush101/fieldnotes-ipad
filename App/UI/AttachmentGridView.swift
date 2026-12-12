import PhotosUI
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A request from the formatting toolbar to open one of the attachment
/// pickers. `AttachmentGridView` consumes the request and resets it.
enum AttachmentInsertionRequest: Equatable {
    case photo
    case file
}

/// The note's attachments, with QuickLook previews, removal, and the photo and
/// file pickers that save new bytes through the store.
struct AttachmentGridView: View {
    @Environment(NotebookStore.self) private var notebook
    let noteID: UUID
    @Binding var insertionRequest: AttachmentInsertionRequest?

    @State private var photoPickerPresented = false
    @State private var fileImporterPresented = false
    @State private var photoItem: PhotosPickerItem?
    @State private var preview: AttachmentPreview?
    @State private var errorMessage: String?

    private var attachments: [NoteAttachment] {
        notebook.note(id: noteID)?.attachments ?? []
    }

    private let columns = [GridItem(.adaptive(minimum: 108, maximum: 144), spacing: 12)]

    init(noteID: UUID, insertionRequest: Binding<AttachmentInsertionRequest?>) {
        self.noteID = noteID
        _insertionRequest = insertionRequest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if attachments.isEmpty {
                Text("No attachments yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(attachments) { attachment in
                        cell(for: attachment)
                    }
                }
                Divider()
            }

            insertButtons
        }
        .photosPicker(isPresented: $photoPickerPresented, selection: $photoItem, matching: .images)
        .fileImporter(
            isPresented: $fileImporterPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                for url in urls {
                    importFile(from: url)
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await importPhoto(item) }
        }
        .onChange(of: insertionRequest) { _, _ in
            consumeInsertionRequest()
        }
        .onAppear {
            // The toolbar can insert the grid and request a picker in the same
            // update; `onChange` does not fire for an initial value.
            consumeInsertionRequest()
        }
        .fullScreenCover(item: $preview) { item in
            AttachmentPreviewView(preview: item)
        }
        .alert(
            "Attachment error",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Cells

    private func consumeInsertionRequest() {
        guard let request = insertionRequest else { return }
        insertionRequest = nil
        switch request {
        case .photo:
            photoPickerPresented = true
        case .file:
            fileImporterPresented = true
        }
    }

    private var insertButtons: some View {
        HStack(spacing: 18) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Image(systemName: "photo")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Color(uiColor: .systemYellow))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Insert photo")

            Button {
                fileImporterPresented = true
            } label: {
                Image(systemName: "doc")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Color(uiColor: .systemYellow))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Insert file")

            Spacer(minLength: 0)
        }
    }

    private func cell(for attachment: NoteAttachment) -> some View {
        let url = notebook.attachmentURL(attachment.id, in: noteID)
        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(uiColor: .tertiarySystemFill))
                thumbnail(for: attachment, url: url)
            }
            .frame(height: 116)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                typeBadge(for: attachment)
            }

            Text(attachment.filename)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let url {
                preview = AttachmentPreview(url: url)
            }
        }
        .contextMenu {
            if let url {
                Button("Preview", systemImage: "eye") {
                    preview = AttachmentPreview(url: url)
                }
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            Button("Remove", systemImage: "trash", role: .destructive) {
                notebook.removeAttachment(attachment.id, from: noteID)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(url == nil ? AccessibilityTraits() : .isButton)
        .accessibilityLabel(attachment.filename)
        .accessibilityHint(url == nil ? "The attachment file is missing." : "Opens a preview.")
        .accessibilityAction {
            if let url { preview = AttachmentPreview(url: url) }
        }
    }

    @ViewBuilder
    private func thumbnail(for attachment: NoteAttachment, url: URL?) -> some View {
        if let url,
           let type = UTType(attachment.typeIdentifier),
           type.conforms(to: .image),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        } else {
            Image(systemName: iconName(for: attachment))
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func typeBadge(for attachment: NoteAttachment) -> some View {
        Image(systemName: iconName(for: attachment))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(.black.opacity(0.55), in: Circle())
            .padding(7)
            .accessibilityHidden(true)
    }

    private func iconName(for attachment: NoteAttachment) -> String {
        guard let type = UTType(attachment.typeIdentifier) else { return "doc" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .text) { return "doc.text" }
        if type.conforms(to: .image) { return "photo" }
        return "doc"
    }

    // MARK: - Importing

    private func importFile(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: url.pathExtension)
                ?? UTType.data
            notebook.addAttachment(
                data: data,
                filename: url.lastPathComponent,
                typeIdentifier: type.identifier,
                to: noteID
            )
        } catch {
            errorMessage = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    @MainActor
    private func importPhoto(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                errorMessage = "The selected photo could not be loaded."
                return
            }
            let type = item.supportedContentTypes.first ?? UTType.image
            let extensionName = type.preferredFilenameExtension ?? "img"
            notebook.addAttachment(
                data: data,
                filename: "Photo-\(UUID().uuidString.prefix(8)).\(extensionName)",
                typeIdentifier: type.identifier,
                to: noteID
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Preview

private struct AttachmentPreview: Identifiable {
    let id = UUID()
    let url: URL
}

private struct AttachmentPreviewView: View {
    let preview: AttachmentPreview
    @Environment(\.dismiss) private var dismiss

    init(preview: AttachmentPreview) {
        self.preview = preview
    }

    var body: some View {
        NavigationStack {
            QuickLookPreview(url: preview.url)
                .ignoresSafeArea()
                .navigationTitle(preview.url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// Hosts a `QLPreviewController` so the attachment can be previewed with the
/// system's QuickLook renderers.
struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}
