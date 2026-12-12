import PencilKit
import SwiftUI
import UIKit

// MARK: - Pure formatting helpers

/// Foundation-only formatting helpers shared by the editor, the tag editor,
/// and the export sheet. They are kept free of UIKit so they can be tested as
/// plain value transformations.
enum NoteFormatting {
    /// Extracts `#hashtags` from body text. Bare hashes, hashes embedded in a
    /// word, and URL fragments are ignored. Tags are de-duplicated
    /// case-insensitively while keeping their original spelling and order.
    static func tags(in text: String) -> [String] {
        let pattern = "(?<![\\p{L}\\p{N}_#])#([\\p{L}\\p{N}_][\\p{L}\\p{N}_-]*)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))

        var seen = Set<String>()
        var result: [String] = []
        for match in matches where match.numberOfRanges > 1 {
            var tag = nsText.substring(with: match.range(at: 1))
            while tag.hasSuffix("-") { tag.removeLast() }
            guard !tag.isEmpty else { continue }
            let key = tag.lowercased()
            if seen.insert(key).inserted {
                result.append(tag)
            }
        }
        return result
    }

    /// A short human-readable summary of a checklist's progress.
    static func checklistSummary(_ items: [ChecklistItem]) -> String {
        guard !items.isEmpty else { return "No checklist items" }
        let completed = items.filter(\.isChecked).count
        if completed == items.count { return "All \(items.count) complete" }
        if completed == 0 { return "\(items.count) items" }
        return "\(completed) of \(items.count) complete"
    }

    /// A single-line preview: whitespace is collapsed and long text is
    /// truncated with an ellipsis.
    static func snippet(from text: String, limit: Int = 140) -> String {
        let collapsed = text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard collapsed.count > limit, limit > 0 else { return collapsed }
        let prefix = String(collapsed.prefix(max(0, limit - 1)))
            .trimmingCharacters(in: .whitespaces)
        return prefix + "…"
    }

    /// Renders a note as plain text for the clipboard, keeping the title,
    /// body, checklist, and attachment names without any Markdown syntax.
    static func plainText(for note: Note) -> String {
        var sections: [String] = []

        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        sections.append(title.isEmpty ? "Untitled note" : title)

        let body = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            sections.append(body)
        }

        if !note.checklist.isEmpty {
            let lines = note.checklist.map { item in
                "\(item.isChecked ? "☑" : "☐")  \(item.text)"
            }
            sections.append(lines.joined(separator: "\n"))
        }

        if !note.attachments.isEmpty {
            sections.append(note.attachments.map(\.filename).joined(separator: "\n"))
        }

        return sections.joined(separator: "\n\n") + "\n"
    }

    /// Renders a note as Markdown, including its tags, body, checklist,
    /// attachments, and a sketch reference when ink is present.
    static func markdown(for note: Note) -> String {
        var sections: [String] = []

        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        sections.append("# " + (title.isEmpty ? "Untitled note" : title))

        if !note.tags.isEmpty {
            sections.append("Tags: " + note.tags.map { "#\($0)" }.joined(separator: " "))
        }

        let body = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            sections.append(body)
        }

        if !note.checklist.isEmpty {
            var lines = ["## Checklist"]
            for item in note.checklist {
                lines.append("- [\(item.isChecked ? "x" : " ")] \(item.text)")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        if !note.attachments.isEmpty {
            var lines = ["## Attachments"]
            for attachment in note.attachments {
                lines.append("- \(attachment.filename)")
            }
            sections.append(lines.joined(separator: "\n"))
        }

        if note.drawingData != nil {
            sections.append("## Sketch\n![Sketch](sketch.png)")
        }

        return sections.joined(separator: "\n\n") + "\n"
    }

    /// A filesystem-safe base name for exported files.
    static func exportBaseName(for note: Note) -> String {
        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = title.isEmpty ? "Untitled note" : title
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>#")
            .union(.newlines)
            .union(.controlCharacters)
        let sanitized = base.unicodeScalars
            .map { illegal.contains($0) ? "-" : String($0) }
            .joined()
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let fallback = sanitized.isEmpty ? "Note" : sanitized
        return String(fallback.prefix(60))
    }
}

// MARK: - PDF rendering

/// Draws a note into a paginated PDF using TextKit for the text flow and
/// PencilKit for the ink.
@MainActor
enum NotePDFRenderer {
    static func pdfData(for note: Note, inkImage: UIImage?) -> Data {
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let margin: CGFloat = 54
        let contentWidth = pageBounds.width - margin * 2
        let pageContentHeight = pageBounds.height - margin * 2

        let storage = NSTextStorage(attributedString: documentText(for: note))
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        layoutManager.usesFontLeading = true

        var containers: [NSTextContainer] = []
        var glyphRanges: [NSRange] = []
        var finished = false
        while !finished {
            let container = NSTextContainer(
                size: CGSize(width: contentWidth, height: pageContentHeight)
            )
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)
            let glyphRange = layoutManager.glyphRange(for: container)
            containers.append(container)
            glyphRanges.append(glyphRange)
            if glyphRange.length == 0 || NSMaxRange(glyphRange) >= layoutManager.numberOfGlyphs {
                finished = true
            }
        }

        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { context in
            for (index, glyphRange) in glyphRanges.enumerated() {
                context.beginPage()
                if glyphRange.length > 0 {
                    layoutManager.drawGlyphs(
                        forGlyphRange: glyphRange,
                        at: CGPoint(x: margin, y: margin)
                    )
                }

                guard index == glyphRanges.count - 1, let inkImage else { continue }
                let used = layoutManager.usedRect(for: containers[index])
                let inkTop = margin + used.maxY + 24
                let available = pageBounds.height - margin - inkTop
                if available > 100 {
                    draw(inkImage, in: CGRect(
                        x: margin,
                        y: inkTop,
                        width: contentWidth,
                        height: available
                    ))
                } else {
                    context.beginPage()
                    draw(inkImage, in: CGRect(
                        x: margin,
                        y: margin,
                        width: contentWidth,
                        height: pageContentHeight
                    ))
                }
            }
        }
    }

    /// Renders the note's stored PencilKit drawing onto an opaque white
    /// background so light ink stays visible in the PDF.
    static func inkImage(for note: Note) -> UIImage? {
        guard let data = note.drawingData,
              let drawing = try? PKDrawing(data: data),
              !drawing.strokes.isEmpty else {
            return nil
        }
        let bounds = drawing.bounds.insetBy(dx: -16, dy: -16)
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let ink = drawing.image(from: bounds, scale: 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: bounds.size))
            ink.draw(in: CGRect(origin: .zero, size: bounds.size))
        }
    }

    private static func draw(_ image: UIImage, in rect: CGRect) {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
        let drawRect = CGRect(
            x: rect.midX - drawSize.width / 2,
            y: rect.minY,
            width: drawSize.width,
            height: drawSize.height
        )
        image.draw(in: drawRect)
    }

    private static func documentText(for note: Note) -> NSAttributedString {
        let document = NSMutableAttributedString()

        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        document.append(NSAttributedString(
            string: (title.isEmpty ? "Untitled note" : title) + "\n",
            attributes: [
                .font: UIFont.systemFont(ofSize: 28, weight: .bold),
                .foregroundColor: UIColor.label
            ]
        ))

        var metadata = [note.updatedAt.formatted(date: .long, time: .shortened)]
        if !note.tags.isEmpty {
            metadata.append(note.tags.map { "#\($0)" }.joined(separator: " "))
        }
        document.append(NSAttributedString(
            string: metadata.joined(separator: "   ") + "\n",
            attributes: [
                .font: UIFont.systemFont(ofSize: 11),
                .foregroundColor: UIColor.secondaryLabel
            ]
        ))

        let body = noteBody(note)
        if body.length > 0 {
            document.append(NSAttributedString(string: "\n"))
            document.append(body)
        }

        let headingAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: UIColor.label
        ]

        if !note.checklist.isEmpty {
            document.append(NSAttributedString(string: "\n\nChecklist\n", attributes: headingAttributes))
            for item in note.checklist {
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 13),
                    .foregroundColor: item.isChecked ? UIColor.secondaryLabel : UIColor.label
                ]
                if item.isChecked {
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                document.append(NSAttributedString(
                    string: "\(item.isChecked ? "☑" : "☐")  \(item.text)\n",
                    attributes: attributes
                ))
            }
        }

        if !note.attachments.isEmpty {
            document.append(NSAttributedString(string: "\nAttachments\n", attributes: headingAttributes))
            for attachment in note.attachments {
                document.append(NSAttributedString(
                    string: "• \(attachment.filename)\n",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 13),
                        .foregroundColor: UIColor.label
                    ]
                ))
            }
        }

        return document
    }

    private static func noteBody(_ note: Note) -> NSAttributedString {
        if let data = note.richTextData, let restored = RichTextCoding.attributedString(from: data) {
            return restored
        }
        guard !note.body.isEmpty else { return NSAttributedString() }
        return NSAttributedString(
            string: note.body,
            attributes: [
                .font: UIFont.systemFont(ofSize: 13),
                .foregroundColor: UIColor.label
            ]
        )
    }
}

// MARK: - Share sheet

/// Exports a note as PDF or Markdown and offers the system share sheet plus a
/// copy-to-clipboard action.
struct NoteShareSheet: View {
    @Environment(NotebookStore.self) private var notebook
    @Environment(\.dismiss) private var dismiss
    let noteID: UUID

    @State private var pdfURL: URL?
    @State private var markdownURL: URL?
    @State private var copiedMarkdown = false
    @State private var copiedText = false
    @State private var exportError: String?

    init(noteID: UUID) {
        self.noteID = noteID
    }

    private var note: Note? {
        notebook.note(id: noteID)
    }

    private var markdown: String {
        note.map { NoteFormatting.markdown(for: $0) } ?? ""
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let note {
                    VStack(alignment: .leading, spacing: 0) {
                        actionList(for: note)
                        Divider().padding(.vertical, 16)
                        previewSection(for: note)
                        Divider().padding(.vertical, 16)
                        detailsSection(for: note)
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                } else {
                    ContentUnavailableView("Note unavailable", systemImage: "note.text")
                        .padding(.top, 60)
                }
            }
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("Share Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await prepareExports() }
            .alert(
                "Export failed",
                isPresented: Binding(
                    get: { exportError != nil },
                    set: { if !$0 { exportError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(exportError ?? "")
            }
        }
    }

    private func actionList(for note: Note) -> some View {
        VStack(spacing: 0) {
            if let pdfURL {
                ShareLink(item: pdfURL) {
                    actionLabel("Share as PDF", systemImage: "doc.richtext")
                }
                .buttonStyle(.plain)
            } else {
                actionLabel("Preparing PDF…", systemImage: "doc.richtext", isEnabled: false)
            }

            Divider().padding(.leading, 38)

            ShareLink(item: markdown) {
                actionLabel("Share as Markdown", systemImage: "text.alignleft")
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 38)

            if let markdownURL {
                ShareLink(item: markdownURL) {
                    actionLabel("Share Markdown File", systemImage: "doc.plaintext")
                }
                .buttonStyle(.plain)

                Divider().padding(.leading, 38)
            }

            Button {
                UIPasteboard.general.string = NoteFormatting.plainText(for: note)
                copiedText = true
            } label: {
                actionLabel(
                    copiedText ? "Text copied" : "Copy Text",
                    systemImage: copiedText ? "checkmark.circle" : "doc.on.doc"
                )
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 38)

            Button {
                UIPasteboard.general.string = markdown
                copiedMarkdown = true
            } label: {
                actionLabel(
                    copiedMarkdown ? "Markdown copied" : "Copy Markdown",
                    systemImage: copiedMarkdown ? "checkmark.circle" : "doc.on.doc"
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func actionLabel(
        _ title: String,
        systemImage: String,
        isEnabled: Bool = true
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(
                    isEnabled ? Color(uiColor: .systemYellow) : Color.secondary
                )
                .frame(width: 24)

            Text(title)
                .font(.body)
                .foregroundStyle(isEnabled ? Color.primary : Color.secondary)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private func previewSection(for note: Note) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Preview")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(NoteFormatting.snippet(from: markdown, limit: 400))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detailsSection(for note: Note) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Details")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            detailRow("Title", note.title.isEmpty ? "Untitled note" : note.title)
            Divider()
            detailRow("Words", "\(note.body.split(whereSeparator: { $0.isWhitespace }).count)")
            Divider()
            detailRow("Checklist", NoteFormatting.checklistSummary(note.checklist))
            Divider()
            detailRow("Attachments", "\(note.attachments.count)")
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Text(value)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 7)
    }

    @MainActor
    private func prepareExports() {
        guard let note else { return }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldnotesExports", isDirectory: true)
            .appendingPathComponent(noteID.uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let baseName = NoteFormatting.exportBaseName(for: note)

            let pdf = NotePDFRenderer.pdfData(
                for: note,
                inkImage: NotePDFRenderer.inkImage(for: note)
            )
            let pdfFile = directory.appendingPathComponent(baseName + ".pdf")
            try pdf.write(to: pdfFile, options: .atomic)
            pdfURL = pdfFile

            if let data = markdown.data(using: .utf8) {
                let markdownFile = directory.appendingPathComponent(baseName + ".md")
                try data.write(to: markdownFile, options: .atomic)
                markdownURL = markdownFile
            }
        } catch {
            exportError = error.localizedDescription
        }
    }
}
