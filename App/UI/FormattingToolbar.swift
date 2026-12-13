import Observation
import SwiftUI
import UIKit

// MARK: - Formatting state

/// The formatting state at the current selection. The toolbar reads this to
/// highlight active controls, and the editor controller refreshes it whenever
/// the selection or the text changes.
struct TextFormattingState: Equatable {
    var isBold = false
    var isItalic = false
    var isUnderlined = false
    var isStruckThrough = false
    var textStyle: ParagraphTextStyle = .body
}

/// The paragraph styles offered by the text style menu.
enum ParagraphTextStyle: String, CaseIterable, Identifiable {
    case title
    case heading
    case subheading
    case body
    case monospaced

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .title: return "Title"
        case .heading: return "Heading"
        case .subheading: return "Subheading"
        case .body: return "Body"
        case .monospaced: return "Monospaced"
        }
    }

    var font: UIFont {
        switch self {
        case .title:
            return UIFontMetrics(forTextStyle: .title1)
                .scaledFont(for: .systemFont(ofSize: 28, weight: .bold))
        case .heading:
            return UIFontMetrics(forTextStyle: .title2)
                .scaledFont(for: .systemFont(ofSize: 22, weight: .semibold))
        case .subheading:
            return UIFontMetrics(forTextStyle: .title3)
                .scaledFont(for: .systemFont(ofSize: 19, weight: .semibold))
        case .body:
            return UIFont.preferredFont(forTextStyle: .body)
        case .monospaced:
            return UIFontMetrics(forTextStyle: .body)
                .scaledFont(for: .monospacedSystemFont(ofSize: 17, weight: .regular))
        }
    }

    /// Best-effort match of an arbitrary font back to a style, used only to
    /// highlight the current entry in the style menu.
    static func matching(font: UIFont) -> ParagraphTextStyle {
        if font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) {
            return .monospaced
        }
        if font.pointSize >= 26 { return .title }
        if font.pointSize >= 20 { return .heading }
        if font.pointSize >= 18 { return .subheading }
        return .body
    }
}

extension UIFont {
    /// Adds or removes a single symbolic trait while keeping the family and
    /// size of the receiver.
    func toggling(_ trait: UIFontDescriptor.SymbolicTraits) -> UIFont {
        var traits = fontDescriptor.symbolicTraits
        if traits.contains(trait) {
            traits.remove(trait)
        } else {
            traits.insert(trait)
        }
        guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }

    /// Adds symbolic traits without removing any that are already present.
    func applying(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        let merged = fontDescriptor.symbolicTraits.union(traits)
        guard let descriptor = fontDescriptor.withSymbolicTraits(merged) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

// MARK: - Editor controller

/// Bridges the SwiftUI formatting toolbar and the UIKit text view. The text
/// view is held weakly because the representable owns the view hierarchy.
@Observable
final class RichTextEditorController {
    @ObservationIgnored weak var textView: UITextView?
    var formatting = TextFormattingState()

    @MainActor
    func focus() {
        textView?.becomeFirstResponder()
    }

    @MainActor
    func dismissKeyboard() {
        textView?.resignFirstResponder()
    }

    @MainActor
    func refreshFormatting() {
        guard let textView else { return }
        let range = textView.selectedRange
        var state = TextFormattingState()

        if range.length > 0, NSMaxRange(range) <= textView.textStorage.length {
            let storage = textView.textStorage
            var sawFont = false
            var allBold = true
            var allItalic = true
            storage.enumerateAttribute(.font, in: range, options: []) { value, _, _ in
                sawFont = true
                let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
                if !traits.contains(.traitBold) { allBold = false }
                if !traits.contains(.traitItalic) { allItalic = false }
            }
            state.isBold = sawFont && allBold
            state.isItalic = sawFont && allItalic
            if let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont {
                state.textStyle = ParagraphTextStyle.matching(font: font)
            }
            let underline = storage.attribute(.underlineStyle, at: range.location, effectiveRange: nil) as? Int ?? 0
            let strike = storage.attribute(.strikethroughStyle, at: range.location, effectiveRange: nil) as? Int ?? 0
            state.isUnderlined = underline != 0
            state.isStruckThrough = strike != 0
        } else {
            let attributes = textView.typingAttributes
            if let font = attributes[.font] as? UIFont {
                state.isBold = font.fontDescriptor.symbolicTraits.contains(.traitBold)
                state.isItalic = font.fontDescriptor.symbolicTraits.contains(.traitItalic)
                state.textStyle = ParagraphTextStyle.matching(font: font)
            }
            state.isUnderlined = (attributes[.underlineStyle] as? Int ?? 0) != 0
            state.isStruckThrough = (attributes[.strikethroughStyle] as? Int ?? 0) != 0
        }

        formatting = state
    }

    @MainActor
    func toggleBold() {
        toggleTrait(.traitBold)
    }

    @MainActor
    func toggleItalic() {
        toggleTrait(.traitItalic)
    }

    @MainActor
    func toggleUnderline() {
        toggleAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue)
    }

    @MainActor
    func toggleStrikethrough() {
        toggleAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue)
    }

    @MainActor
    func applyStyle(_ style: ParagraphTextStyle) {
        guard let textView else { return }

        var typingAttributes = textView.typingAttributes
        typingAttributes[.font] = style.font
        textView.typingAttributes = typingAttributes

        guard textView.textStorage.length > 0 else {
            refreshFormatting()
            return
        }
        let storage = textView.textStorage

        let paragraphRange = (storage.string as NSString).paragraphRange(for: textView.selectedRange)
        guard paragraphRange.length > 0, NSMaxRange(paragraphRange) <= storage.length else {
            refreshFormatting()
            return
        }

        performUndoableEdit(on: textView, range: paragraphRange) {
            storage.beginEditing()
            storage.enumerateAttribute(.font, in: paragraphRange, options: []) { value, subrange, _ in
                let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
                var font = style.font
                if traits.contains(.traitBold) { font = font.applying(.traitBold) }
                if traits.contains(.traitItalic) { font = font.applying(.traitItalic) }
                storage.addAttribute(.font, value: font, range: subrange)
            }
            storage.endEditing()
        }
    }

    @MainActor
    private func toggleTrait(_ trait: UIFontDescriptor.SymbolicTraits) {
        guard let textView else { return }
        let range = textView.selectedRange

        if range.length == 0 {
            var attributes = textView.typingAttributes
            let font = (attributes[.font] as? UIFont) ?? ParagraphTextStyle.body.font
            attributes[.font] = font.toggling(trait)
            textView.typingAttributes = attributes
            refreshFormatting()
            return
        }

        guard NSMaxRange(range) <= textView.textStorage.length else { return }
        let storage = textView.textStorage
        performUndoableEdit(on: textView, range: range) {
            storage.beginEditing()
            storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
                let font = (value as? UIFont) ?? ParagraphTextStyle.body.font
                storage.addAttribute(.font, value: font.toggling(trait), range: subrange)
            }
            storage.endEditing()
        }
    }

    @MainActor
    private func toggleAttribute(_ key: NSAttributedString.Key, value: Int) {
        guard let textView else { return }
        let range = textView.selectedRange

        if range.length == 0 {
            var attributes = textView.typingAttributes
            let isActive = (attributes[key] as? Int ?? 0) != 0
            if isActive {
                attributes.removeValue(forKey: key)
            } else {
                attributes[key] = value
            }
            textView.typingAttributes = attributes
            refreshFormatting()
            return
        }

        guard NSMaxRange(range) <= textView.textStorage.length else { return }
        let storage = textView.textStorage
        let isActive = (storage.attribute(key, at: range.location, effectiveRange: nil) as? Int ?? 0) != 0
        performUndoableEdit(on: textView, range: range) {
            storage.beginEditing()
            if isActive {
                storage.removeAttribute(key, range: range)
            } else {
                storage.addAttribute(key, value: value, range: range)
            }
            storage.endEditing()
        }
    }

    /// Applies an attribute edit, notifies the delegate so the note is saved,
    /// and registers an undo step that restores the previous attributes.
    @MainActor
    private func performUndoableEdit(on textView: UITextView, range: NSRange, edit: () -> Void) {
        let storage = textView.textStorage
        let previous = storage.attributedSubstring(from: range)
        edit()
        textView.delegate?.textViewDidChange?(textView)
        refreshFormatting()
        registerUndo(on: textView, range: range, restoring: previous)
    }

    @MainActor
    private func registerUndo(on textView: UITextView, range: NSRange, restoring previous: NSAttributedString) {
        guard let undoManager = textView.undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.restore(range: range, with: previous)
            }
        }
        undoManager.setActionName("Formatting")
    }

    @MainActor
    private func restore(range: NSRange, with attributed: NSAttributedString) {
        guard let textView else { return }
        let storage = textView.textStorage
        guard NSMaxRange(range) <= storage.length else { return }
        let current = storage.attributedSubstring(from: range)
        storage.beginEditing()
        storage.replaceCharacters(in: range, with: attributed)
        storage.endEditing()
        textView.delegate?.textViewDidChange?(textView)
        refreshFormatting()
        registerUndo(on: textView, range: range, restoring: current)
    }
}

// MARK: - Formatting toolbar

/// The formatting accessory shown above the keyboard (and kept at the bottom
/// of the note when the keyboard is hidden). It is a horizontal strip of plain
/// icons, with no bordered buttons, matching Notes on iPad.
struct FormattingToolbar: View {
    let controller: RichTextEditorController
    var isChecklistActive = false
    var isTagsActive = false
    let onToggleChecklist: () -> Void
    let onInsertAttachment: (AttachmentInsertionRequest) -> Void
    let onShowTags: () -> Void
    var onScanDocument: (() -> Void)? = nil
    var onRecordAudio: (() -> Void)? = nil
    var markupAttachments: [NoteAttachment] = []
    var onOpenMarkup: ((NoteAttachment) -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                styleMenu
                groupGap
                formatButton("Bold", systemImage: "bold", isActive: controller.formatting.isBold) {
                    controller.toggleBold()
                }
                formatButton("Italic", systemImage: "italic", isActive: controller.formatting.isItalic) {
                    controller.toggleItalic()
                }
                formatButton("Underline", systemImage: "underline", isActive: controller.formatting.isUnderlined) {
                    controller.toggleUnderline()
                }
                formatButton("Strikethrough", systemImage: "strikethrough", isActive: controller.formatting.isStruckThrough) {
                    controller.toggleStrikethrough()
                }
                groupGap
                formatButton("Checklist", systemImage: "checklist", isActive: isChecklistActive) {
                    onToggleChecklist()
                }
                if let onScanDocument {
                    formatButton("Scan document", systemImage: "doc.viewfinder", action: onScanDocument)
                }
                if !markupAttachments.isEmpty, let onOpenMarkup {
                    markupMenu(onOpenMarkup)
                }
                formatButton("Tags", systemImage: "tag", isActive: isTagsActive) {
                    onShowTags()
                }
                attachmentMenu
                groupGap
                formatButton("Dismiss keyboard", systemImage: "keyboard.chevron.compact.down") {
                    controller.dismissKeyboard()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
        }
        .background(Color(uiColor: .systemBackground))
        .overlay(alignment: .top) {
            Divider()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Formatting")
    }

    /// A little extra room between icon groups without drawing a border.
    private var groupGap: some View {
        Color.clear
            .frame(width: 10, height: 1)
    }

    private var styleMenu: some View {
        Menu {
            ForEach(ParagraphTextStyle.allCases) { style in
                Button {
                    controller.applyStyle(style)
                } label: {
                    if controller.formatting.textStyle == style {
                        Label(style.displayName, systemImage: "checkmark")
                    } else {
                        Text(style.displayName)
                    }
                }
            }
        } label: {
            Text("Aa")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Text style")
    }

    private var attachmentMenu: some View {
        Menu {
            Button("Photo", systemImage: "photo") {
                onInsertAttachment(.photo)
            }
            Button("File", systemImage: "doc") {
                onInsertAttachment(.file)
            }
            if let onRecordAudio {
                Button("Audio Recording", systemImage: "waveform") {
                    onRecordAudio()
                }
            }
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 17))
                .foregroundStyle(Color.primary)
                .frame(width: 36, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Insert attachment")
    }

    private func markupMenu(_ action: @escaping (NoteAttachment) -> Void) -> some View {
        Menu {
            ForEach(markupAttachments) { attachment in
                Button(attachment.filename) {
                    action(attachment)
                }
            }
        } label: {
            Image(systemName: "pencil.tip.crop.circle")
                .font(.system(size: 17))
                .foregroundStyle(Color.primary)
                .frame(width: 36, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Mark up attachment")
    }

    private func formatButton(
        _ title: String,
        systemImage: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17))
                .frame(width: 36, height: 40)
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

// MARK: - Rich text editor

/// A `UITextView` that grows with its content so it can live inside the note's
/// outer scroll view.
struct RichTextEditor: UIViewRepresentable {
    let noteID: UUID
    let richTextData: Data?
    let plainText: String
    let controller: RichTextEditorController
    let onChange: (NSAttributedString, Data?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onChange: onChange)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.alwaysBounceVertical = false
        textView.keyboardDismissMode = .interactive
        textView.allowsEditingTextAttributes = true
        textView.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 16, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.typingAttributes = [
            .font: ParagraphTextStyle.body.font,
            .foregroundColor: UIColor.label
        ]
        textView.accessibilityLabel = "Note text"
        controller.textView = textView
        context.coordinator.load(
            noteID: noteID,
            richTextData: richTextData,
            plainText: plainText,
            into: textView
        )
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        controller.textView = textView
        context.coordinator.onChange = onChange
        context.coordinator.loadIfNeeded(
            noteID: noteID,
            richTextData: richTextData,
            plainText: plainText,
            into: textView
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView textView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let fitting = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(fitting.height, 220))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        weak var controller: RichTextEditorController?
        var onChange: (NSAttributedString, Data?) -> Void
        private var loadedNoteID: UUID?
        private var lastLoadedData: Data?
        private var lastEmittedData: Data?
        private var lastLoadedPlainText: String?

        init(controller: RichTextEditorController, onChange: @escaping (NSAttributedString, Data?) -> Void) {
            self.controller = controller
            self.onChange = onChange
        }

        func load(noteID: UUID, richTextData: Data?, plainText: String, into textView: UITextView) {
            loadedNoteID = noteID
            lastLoadedData = richTextData
            lastLoadedPlainText = plainText
            lastEmittedData = nil

            let attributed: NSAttributedString
            if let richTextData, let restored = RichTextCoding.attributedString(from: richTextData) {
                attributed = restored
            } else {
                attributed = NSAttributedString(
                    string: plainText,
                    attributes: [
                        .font: ParagraphTextStyle.body.font,
                        .foregroundColor: UIColor.label
                    ]
                )
            }
            textView.attributedText = attributed
            textView.selectedRange = NSRange(location: attributed.length, length: 0)
            textView.typingAttributes = [
                .font: ParagraphTextStyle.body.font,
                .foregroundColor: UIColor.label
            ]
        }

        func loadIfNeeded(noteID: UUID, richTextData: Data?, plainText: String, into textView: UITextView) {
            guard loadedNoteID == noteID else {
                load(noteID: noteID, richTextData: richTextData, plainText: plainText, into: textView)
                return
            }
            // Never reload while the person is typing: it would move the caret
            // and throw away the text view's undo stack.
            guard !textView.isFirstResponder else { return }

            if let richTextData {
                guard richTextData != lastLoadedData, richTextData != lastEmittedData else { return }
                load(noteID: noteID, richTextData: richTextData, plainText: plainText, into: textView)
            } else if plainText != lastLoadedPlainText {
                load(noteID: noteID, richTextData: nil, plainText: plainText, into: textView)
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            textView.invalidateIntrinsicContentSize()
            let data = RichTextCoding.data(from: textView.attributedText)
            lastEmittedData = data
            onChange(textView.attributedText, data)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            MainActor.assumeIsolated {
                controller?.refreshFormatting()
            }
        }
    }
}

// MARK: - Rich text coding

/// Converts between attributed strings and the persisted rich text blob.
/// RTFD is preferred; RTF is used as a fallback when the platform refuses to
/// serialize a plain-text document as a flat RTFD payload.
enum RichTextCoding {
    static func data(from attributed: NSAttributedString) -> Data? {
        guard attributed.length > 0 else { return nil }
        let range = NSRange(location: 0, length: attributed.length)
        let types: [NSAttributedString.DocumentType] = [.rtfd, .rtf]
        var firstData: Data?

        for type in types {
            let attributes: [NSAttributedString.DocumentAttributeKey: Any] = [
                .documentType: type,
                .characterEncoding: String.Encoding.utf8.rawValue
            ]
            guard let data = try? attributed.data(from: range, documentAttributes: attributes) else {
                continue
            }
            if firstData == nil { firstData = data }

            // Prefer a representation this app can read back unchanged.
            if let decoded = try? NSAttributedString(
                data: data,
                options: [.documentType: type],
                documentAttributes: nil
            ), decoded.string == attributed.string {
                return data
            }
        }
        return firstData
    }

    static func attributedString(from data: Data) -> NSAttributedString? {
        let types: [NSAttributedString.DocumentType] = [.rtfd, .rtf, .html]
        for type in types {
            if let attributed = try? NSAttributedString(
                data: data,
                options: [.documentType: type],
                documentAttributes: nil
            ), !attributed.string.isEmpty {
                return attributed
            }
        }
        return nil
    }
}
