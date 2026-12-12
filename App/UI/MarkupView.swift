import PDFKit
import PencilKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Opens an image or PDF attachment in a PencilKit markup canvas with a system
/// tool picker plus color/width controls, then saves the flattened result as a
/// new attachment on the same note.
struct MarkupView: View {
    @Environment(NotebookStore.self) private var notebook
    @Environment(\.dismiss) private var dismiss

    let noteID: UUID
    let attachment: NoteAttachment

    @State private var source: MarkupSource?
    @State private var baseImage: UIImage?
    @State private var pageIndex = 0
    @State private var drawing = PKDrawing()
    @State private var pageDrawings: [Int: PKDrawing] = [:]
    @State private var pageCanvasSizes: [Int: CGSize] = [:]
    @State private var canvasController = MarkupCanvasController()
    @State private var tool: MarkupTool = .pen
    @State private var inkColor: UIColor = .black
    @State private var lineWidth: CGFloat = 3
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var didLoad = false
    @State private var isSaving = false

    init(noteID: UUID, attachment: NoteAttachment) {
        self.noteID = noteID
        self.attachment = attachment
    }

    /// Whether an attachment is an image or PDF and can be opened here.
    static func supports(_ attachment: NoteAttachment) -> Bool {
        if let type = UTType(attachment.typeIdentifier) {
            return type.conforms(to: .image) || type.conforms(to: .pdf)
        }
        let extensionName = URL(fileURLWithPath: attachment.filename)
            .pathExtension
            .lowercased()
        return ["png", "jpg", "jpeg", "heic", "gif", "pdf"].contains(extensionName)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let loadError {
                    ContentUnavailableView(
                        "Markup unavailable",
                        systemImage: "pencil.tip.crop.circle.badge.exclamationmark",
                        description: Text(loadError)
                    )
                } else if let baseImage {
                    editorContent(baseImage)
                } else {
                    ProgressView("Opening attachment…")
                }
            }
            .navigationTitle("Markup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Save Markup") { saveMarkup() }
                        .disabled(baseImage == nil || isSaving)
                }
            }
            .onAppear { load() }
            .alert(
                "Markup error",
                isPresented: Binding(
                    get: { saveError != nil },
                    set: { if !$0 { saveError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    // MARK: - Editor

    private func editorContent(_ image: UIImage) -> some View {
        VStack(spacing: 12) {
            if pageCount > 1 {
                pageNavigation
            }

            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                MarkupCanvasRepresentable(drawing: $drawing, controller: canvasController)
            }
            .aspectRatio(baseAspectRatio, contentMode: .fit)
            .frame(maxHeight: 520)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 16)
            .accessibilityLabel("Markup canvas")

            toolControls
            Spacer(minLength: 0)
        }
    }

    private var pageNavigation: some View {
        HStack(spacing: 16) {
            Button {
                selectPage(pageIndex - 1)
            } label: {
                Label("Previous page", systemImage: "chevron.left")
            }
            .disabled(pageIndex <= 0)

            Text("Page \(pageIndex + 1) of \(pageCount)")
                .font(.footnote.monospacedDigit())

            Button {
                selectPage(pageIndex + 1)
            } label: {
                Label("Next page", systemImage: "chevron.right")
            }
            .disabled(pageIndex >= pageCount - 1)
        }
        .buttonStyle(.bordered)
    }

    private var toolControls: some View {
        VStack(spacing: 10) {
            Picker("Tool", selection: $tool) {
                ForEach(MarkupTool.allCases) { tool in
                    Text(tool.title).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .onChange(of: tool) { _, _ in applyTool() }

            HStack(spacing: 12) {
                ForEach(Array(MarkupPalette.colors.enumerated()), id: \.offset) { _, color in
                    Button {
                        inkColor = color
                        applyTool()
                    } label: {
                        Circle()
                            .fill(Color(uiColor: color))
                            .frame(width: 24, height: 24)
                            .overlay {
                                Circle().strokeBorder(
                                    inkColor.isEqual(color)
                                        ? Color.accentColor
                                        : Color.primary.opacity(0.15),
                                    lineWidth: inkColor.isEqual(color) ? 3 : 1
                                )
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ink color")
                }

                Spacer()

                Button {
                    canvasController.showToolPicker()
                } label: {
                    Label("Tools", systemImage: "pencil.tip.crop.circle")
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)

            HStack(spacing: 10) {
                Image(systemName: "pencil.tip")
                    .foregroundStyle(.secondary)
                Slider(value: $lineWidth, in: 1...24)
                    .onChange(of: lineWidth) { _, _ in applyTool() }
                Text("\(Int(lineWidth)) pt")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Loading

    private var pageCount: Int {
        source?.pageCount ?? 1
    }

    private var baseAspectRatio: CGFloat {
        guard let baseImage, baseImage.size.height > 0 else { return 1 }
        return baseImage.size.width / baseImage.size.height
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true

        guard let url = notebook.attachmentURL(attachment.id, in: noteID),
              let source = MarkupSource(url: url, typeIdentifier: attachment.typeIdentifier) else {
            loadError = "The attachment could not be opened for markup."
            return
        }
        self.source = source
        pageIndex = 0
        baseImage = source.image(for: 0)
    }

    private func selectPage(_ index: Int) {
        guard let source, index >= 0, index < source.pageCount, index != pageIndex else { return }
        pageDrawings[pageIndex] = canvasController.currentDrawing() ?? drawing
        if let size = canvasController.currentCanvasSize() {
            pageCanvasSizes[pageIndex] = size
        }
        pageIndex = index
        drawing = pageDrawings[index] ?? PKDrawing()
        baseImage = source.image(for: index)
    }

    private func applyTool() {
        canvasController.setTool(tool.pkTool(color: inkColor, width: lineWidth))
    }

    // MARK: - Saving

    @MainActor
    private func saveMarkup() {
        guard let source, !isSaving else { return }
        guard let canvasSize = canvasController.currentCanvasSize(),
              canvasSize.width > 1,
              canvasSize.height > 1 else {
            saveError = "The markup canvas is not ready yet."
            return
        }

        var drawings = pageDrawings
        drawings[pageIndex] = canvasController.currentDrawing() ?? drawing
        var canvasSizes = pageCanvasSizes
        canvasSizes[pageIndex] = canvasSize
        pageDrawings = drawings
        pageCanvasSizes = canvasSizes
        isSaving = true
        defer { isSaving = false }

        switch source {
        case .image(let image):
            saveImage(image, drawings: drawings, canvasSize: canvasSize)
        case .pdf(let document):
            savePDF(document, drawings: drawings, canvasSizes: canvasSizes, fallbackCanvasSize: canvasSize)
        }
    }

    @MainActor
    private func saveImage(_ image: UIImage, drawings: [Int: PKDrawing], canvasSize: CGSize) {
        let outputSize = image.size
        guard outputSize.width > 0, outputSize.height > 0 else {
            saveError = "The image has no drawable size."
            return
        }

        let scale = outputSize.width / canvasSize.width
        let ink = drawingImage(drawings[0], canvasSize: canvasSize, scale: scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let flattened = UIGraphicsImageRenderer(size: outputSize, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: outputSize))
            image.draw(in: CGRect(origin: .zero, size: outputSize))
            ink?.draw(in: CGRect(origin: .zero, size: outputSize))
        }

        guard let data = flattened.jpegData(compressionQuality: 0.9) else {
            saveError = "The markup could not be encoded as JPEG."
            return
        }
        notebook.addAttachment(
            data: data,
            filename: markupFilename(extension: "jpg"),
            typeIdentifier: UTType.jpeg.identifier,
            to: noteID
        )
        dismiss()
    }

    @MainActor
    private func savePDF(
        _ document: PDFDocument,
        drawings: [Int: PKDrawing],
        canvasSizes: [Int: CGSize],
        fallbackCanvasSize: CGSize
    ) {
        guard document.pageCount > 0,
              let firstPage = document.page(at: 0) else {
            saveError = "The PDF has no pages."
            return
        }

        let renderer = UIGraphicsPDFRenderer(bounds: firstPage.bounds(for: .mediaBox))
        let data = renderer.pdfData { context in
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                context.beginPage(
                    withBounds: CGRect(origin: .zero, size: bounds.size),
                    pageInfo: [:]
                )

                let cgContext = context.cgContext
                cgContext.saveGState()
                cgContext.translateBy(x: 0, y: bounds.height)
                cgContext.scaleBy(x: 1, y: -1)
                page.draw(with: .mediaBox, to: cgContext)
                cgContext.restoreGState()

                let canvasSize = canvasSizes[index] ?? fallbackCanvasSize
                if let ink = drawingImage(
                    drawings[index],
                    canvasSize: canvasSize,
                    scale: bounds.width / canvasSize.width
                ) {
                    ink.draw(in: CGRect(origin: .zero, size: bounds.size))
                }
            }
        }

        notebook.addAttachment(
            data: data,
            filename: markupFilename(extension: "pdf"),
            typeIdentifier: UTType.pdf.identifier,
            to: noteID
        )
        dismiss()
    }

    private func drawingImage(
        _ drawing: PKDrawing?,
        canvasSize: CGSize,
        scale: CGFloat
    ) -> UIImage? {
        guard let drawing, !drawing.strokes.isEmpty, scale > 0 else { return nil }
        return drawing.image(
            from: CGRect(origin: .zero, size: canvasSize),
            scale: scale
        )
    }

    private func markupFilename(extension extensionName: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "Markup-\(formatter.string(from: .now)).\(extensionName)"
    }
}

// MARK: - Source

/// The attachment's drawable pages: a single image, or every page of a PDF.
private enum MarkupSource {
    case image(UIImage)
    case pdf(PDFDocument)

    init?(url: URL, typeIdentifier: String) {
        let type = UTType(typeIdentifier)
        let isPDF = type?.conforms(to: .pdf) == true
            || url.pathExtension.lowercased() == "pdf"

        if isPDF, let document = PDFDocument(url: url) {
            self = .pdf(document)
            return
        }
        if let image = UIImage(contentsOfFile: url.path) {
            self = .image(image)
            return
        }
        if let document = PDFDocument(url: url) {
            self = .pdf(document)
            return
        }
        return nil
    }

    var pageCount: Int {
        switch self {
        case .image:
            return 1
        case .pdf(let document):
            return document.pageCount
        }
    }

    func image(for index: Int) -> UIImage? {
        switch self {
        case .image(let image):
            return index == 0 ? image : nil
        case .pdf(let document):
            guard let page = document.page(at: index) else { return nil }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { return nil }

            let maxDimension: CGFloat = 1800
            let scale = min(2, maxDimension / max(bounds.width, bounds.height))
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))

                let cgContext = context.cgContext
                cgContext.saveGState()
                cgContext.translateBy(x: 0, y: size.height)
                cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: cgContext)
                cgContext.restoreGState()
            }
        }
    }
}

// MARK: - Tools

private enum MarkupTool: String, CaseIterable, Identifiable {
    case pen
    case marker
    case eraser

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pen: return "Pen"
        case .marker: return "Marker"
        case .eraser: return "Eraser"
        }
    }

    func pkTool(color: UIColor, width: CGFloat) -> PKTool {
        switch self {
        case .pen:
            return PKInkingTool(.pen, color: color, width: width)
        case .marker:
            return PKInkingTool(.marker, color: color, width: width)
        case .eraser:
            return PKEraserTool(.vector)
        }
    }
}

private enum MarkupPalette {
    static let colors: [UIColor] = [
        .black,
        .systemRed,
        .systemBlue,
        .systemGreen,
        .systemOrange,
        .systemPurple
    ]
}

// MARK: - Canvas bridge

private final class MarkupCanvasController {
    weak var canvas: PKCanvasView?
    private var toolPicker: PKToolPicker?

    func attach(_ canvas: PKCanvasView) {
        self.canvas = canvas
    }

    func detach(_ canvas: PKCanvasView) {
        guard self.canvas === canvas else { return }
        hideToolPicker()
        self.canvas = nil
    }

    func currentDrawing() -> PKDrawing? {
        canvas?.drawing
    }

    func currentCanvasSize() -> CGSize? {
        canvas?.bounds.size
    }

    func setTool(_ tool: PKTool) {
        canvas?.tool = tool
    }

    func showToolPicker() {
        guard let canvas, canvas.window != nil else { return }
        if toolPicker == nil {
            let picker = PKToolPicker()
            picker.addObserver(canvas)
            toolPicker = picker
        }
        if !canvas.isFirstResponder {
            canvas.becomeFirstResponder()
        }
        toolPicker?.setVisible(true, forFirstResponder: canvas)
    }

    func hideToolPicker() {
        guard let canvas else { return }
        toolPicker?.setVisible(false, forFirstResponder: canvas)
    }
}

private struct MarkupCanvasRepresentable: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let controller: MarkupCanvasController

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.alwaysBounceVertical = false
        canvas.alwaysBounceHorizontal = false
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
        canvas.tool = PKInkingTool(.pen, color: .black, width: 3)
        canvas.accessibilityLabel = "Markup drawing area"
        canvas.accessibilityHint = "Draw on the attachment with Apple Pencil or your finger."
        controller.attach(canvas)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        controller.attach(canvas)

        guard canvas.drawing.dataRepresentation() != drawing.dataRepresentation() else { return }
        context.coordinator.isLoadingDrawing = true
        canvas.drawing = drawing
        context.coordinator.isLoadingDrawing = false
    }

    static func dismantleUIView(_ canvas: PKCanvasView, coordinator: Coordinator) {
        coordinator.parent.controller.detach(canvas)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: MarkupCanvasRepresentable
        var isLoadingDrawing = false

        init(parent: MarkupCanvasRepresentable) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isLoadingDrawing else { return }
            parent.drawing = canvasView.drawing
        }
    }
}
