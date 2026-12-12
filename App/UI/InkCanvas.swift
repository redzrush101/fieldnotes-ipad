import Observation
import PencilKit
import SwiftUI
import Vision

/// A persistent PencilKit surface. The representable flushes the outgoing note
/// before loading another note's drawing, so a fast selection change cannot
/// write the old canvas into the newly selected note.
struct InkCanvas: View {
    let noteID: UUID
    let drawingData: Data?
    let onDrawingChanged: (UUID, Data?) -> Void

    @State private var toolPickerRequest: UUID?
    @State private var toolPickerHideRequest: UUID?
    @State private var recognizesInk = false
    @State private var recognitionData: Data?
    @State private var smartScriptRequest: SmartScriptRequest?
    @State private var canvasController = InkCanvasController()
    /// The quick-action palette stays hidden until the person chooses to
    /// draw, so a text note is not covered by ink controls.
    @State private var showsInkTools = false

    init(
        noteID: UUID,
        drawingData: Data?,
        onDrawingChanged: @escaping (UUID, Data?) -> Void
    ) {
        self.noteID = noteID
        self.drawingData = drawingData
        self.onDrawingChanged = onDrawingChanged
    }

    var body: some View {
        PencilCanvasRepresentable(
            noteID: noteID,
            drawingData: drawingData,
            toolPickerRequest: toolPickerRequest,
            toolPickerHideRequest: toolPickerHideRequest,
            controller: canvasController,
            onDrawingChanged: onDrawingChanged
        )
        .frame(maxWidth: .infinity, minHeight: 360)
        .background(Color.clear)
        .accessibilityLabel("Drawing canvas")
        .overlay(alignment: .bottomLeading) {
            if showsInkTools {
                floatingToolbar
                    .padding(.leading, 14)
                    .padding(.bottom, 14)
            }
        }
        .overlay(alignment: .topTrailing) {
            secondaryControls
                .padding(12)
        }
        .sheet(isPresented: $recognizesInk) {
            if let recognitionData {
                InkRecognitionSheet(drawingData: recognitionData)
            }
        }
        .sheet(item: $smartScriptRequest) { request in
            SmartScriptSheet(
                drawing: request.drawing,
                writingWidth: request.writingWidth
            ) { strokes in
                // The sheet is the only insertion path, and it hands
                // strokes back exactly once. Nothing is written to the
                // canvas while the sheet is still open.
                canvasController.insert(strokes)
            }
        }
    }

    // MARK: - Floating palette

    /// The compact quick-action pill that sits over the bottom leading edge
    /// of the inline canvas, like the tool palette in Notes.
    private var floatingToolbar: some View {
        HStack(spacing: 2) {
            toolButton(.pen, systemImage: "pencil.tip", label: "Pen")
            toolButton(.eraser, systemImage: "eraser", label: "Eraser")
            toolButton(.lasso, systemImage: "lasso", label: "Lasso")
            colorMenu

            toolbarDivider

            Button {
                canvasController.undo()
            } label: {
                compactIcon("arrow.uturn.backward")
            }
            .buttonStyle(.plain)
            .disabled(!canvasController.canUndo)
            .opacity(canvasController.canUndo ? 1 : 0.35)
            .accessibilityLabel("Undo")

            Button {
                canvasController.redo()
            } label: {
                compactIcon("arrow.uturn.forward")
            }
            .buttonStyle(.plain)
            .disabled(!canvasController.canRedo)
            .opacity(canvasController.canRedo ? 1 : 0.35)
            .accessibilityLabel("Redo")

            toolbarDivider

            Button {
                openSmartScript()
            } label: {
                compactIcon("wand.and.stars")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Smart Script")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 3)
            .accessibilityHidden(true)
    }

    private func compactIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .frame(width: 36, height: 32)
            .contentShape(Rectangle())
    }

    private func toolButton(_ tool: InkTool, systemImage: String, label: String) -> some View {
        let isSelected = canvasController.activeTool == tool
        return Button {
            canvasController.select(tool)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 36, height: 32)
                .foregroundStyle(isSelected ? Color.black : Color.primary)
                .background(
                    isSelected ? Color.yellow : Color.clear,
                    in: Capsule()
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var colorMenu: some View {
        Menu {
            ForEach(Array(InkPalette.colors.enumerated()), id: \.offset) { _, choice in
                Button {
                    canvasController.setInkColor(choice.color)
                } label: {
                    Label {
                        Text(choice.name)
                    } icon: {
                        Image(systemName: "circle.fill")
                            .foregroundStyle(Color(uiColor: choice.color))
                    }
                }
            }
        } label: {
            Circle()
                .fill(Color(uiColor: canvasController.inkColor))
                .frame(width: 18, height: 18)
                .overlay {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1)
                }
                .frame(width: 36, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Ink color")
    }

    /// Secondary actions that are not part of the quick-action pill. Keeping
    /// them separate leaves the pill compact while preserving recognition and
    /// access to the full system tool picker.
    private var secondaryControls: some View {
        VStack(spacing: 2) {
            if drawingData != nil {
                Button {
                    openRecognition()
                } label: {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Recognize handwriting")
            }

            Button {
                showsInkTools.toggle()
                if showsInkTools {
                    toolPickerRequest = UUID()
                } else {
                    toolPickerHideRequest = UUID()
                }
            } label: {
                Image(systemName: showsInkTools ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 36, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsInkTools ? "Hide drawing tools" : "Show drawing tools")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    /// Captures the live drawing at the moment recognition is requested, so
    /// ink that has not been persisted yet is still transcribed.
    private func openRecognition() {
        if let live = canvasController.currentDrawing(), !live.strokes.isEmpty {
            recognitionData = live.dataRepresentation()
            recognizesInk = true
        } else if let drawingData {
            recognitionData = drawingData
            recognizesInk = true
        }
    }

    /// Captures the live drawing at the moment the sheet opens so that
    /// "Match my handwriting" sees ink that has not been persisted yet.
    private func openSmartScript() {
        let drawing = canvasController.currentDrawing()
            ?? drawingData.flatMap { try? PKDrawing(data: $0) }
            ?? PKDrawing()
        let canvasWidth = canvasController.currentCanvasWidth() ?? 520
        let writingWidth = max(canvasWidth - 48, 240)
        smartScriptRequest = SmartScriptRequest(drawing: drawing, writingWidth: writingWidth)
    }
}

private enum InkTool: Equatable {
    case pen
    case eraser
    case lasso
}

private enum InkPalette {
    static let colors: [(name: String, color: UIColor)] = [
        ("Black", .label),
        ("Gray", .systemGray),
        ("Red", .systemRed),
        ("Orange", .systemOrange),
        ("Green", .systemGreen),
        ("Blue", .systemBlue),
        ("Purple", .systemPurple)
    ]
}

private struct SmartScriptRequest: Identifiable {
    let id = UUID()
    let drawing: PKDrawing
    let writingWidth: CGFloat
}

/// Bridges SwiftUI to the live `DrawingCanvasView` so toolbar actions can read
/// the current drawing, append synthesized ink, and drive undo.
@Observable
private final class InkCanvasController {
    @ObservationIgnored weak var canvas: DrawingCanvasView?
    private(set) var canUndoInsertion = false
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var activeTool: InkTool = .pen
    private(set) var inkColor: UIColor = .label
    @ObservationIgnored private var insertion: Insertion?
    @ObservationIgnored private var storedInkingTool = PKInkingTool(.pen, color: .label, width: 3)

    /// The exact insertion that the Undo button can reverse. It is discarded
    /// as soon as the drawing changes in any other way, so undo can never
    /// restore stale ink over newer strokes.
    private struct Insertion {
        let previousDrawing: PKDrawing
        let strokeCount: Int
        let resultData: Data
    }

    func attach(_ canvas: DrawingCanvasView) {
        if self.canvas !== canvas {
            clearInsertionUndo()
        }
        self.canvas = canvas
        syncToolFromCanvas()
        refreshUndoState()
    }

    func detach(_ canvas: DrawingCanvasView) {
        if self.canvas === canvas {
            self.canvas = nil
            clearInsertionUndo()
        }
    }

    /// Called before the canvas loads another note's drawing.
    func prepareForNoteChange() {
        clearInsertionUndo()
    }

    func currentDrawing() -> PKDrawing? {
        canvas?.drawing
    }

    func currentCanvasWidth() -> CGFloat? {
        canvas?.bounds.width
    }

    // MARK: - Tools

    func select(_ tool: InkTool) {
        activeTool = tool
        guard let canvas else { return }
        if !canvas.isFirstResponder {
            canvas.becomeFirstResponder()
        }
        switch tool {
        case .pen:
            canvas.tool = storedInkingTool
        case .eraser:
            canvas.tool = PKEraserTool(.bitmap)
        case .lasso:
            canvas.tool = PKLassoTool()
        }
        refreshUndoState()
    }

    func setInkColor(_ color: UIColor) {
        let current = canvas?.tool as? PKInkingTool
        let inkType = current?.ink.inkType ?? storedInkingTool.ink.inkType
        let width = current?.width ?? storedInkingTool.width
        let tool = PKInkingTool(inkType, color: color, width: width)
        storedInkingTool = tool
        inkColor = color
        activeTool = .pen
        if let canvas, !canvas.isFirstResponder {
            canvas.becomeFirstResponder()
        }
        canvas?.tool = tool
        refreshUndoState()
    }

    /// Keeps the floating pill in step with tools chosen from the system
    /// PencilKit picker.
    func syncToolFromCanvas() {
        guard let tool = canvas?.tool else { return }
        if let inking = tool as? PKInkingTool {
            storedInkingTool = inking
            if !inkColor.isEqual(inking.ink.color) {
                inkColor = inking.ink.color
            }
            if activeTool != .pen {
                activeTool = .pen
            }
        } else if tool is PKEraserTool {
            if activeTool != .eraser {
                activeTool = .eraser
            }
        } else if tool is PKLassoTool {
            if activeTool != .lasso {
                activeTool = .lasso
            }
        }
    }

    // MARK: - Undo

    func refreshUndoState() {
        let manager = canvas?.undoManager
        let newCanUndo = canUndoInsertion || (manager?.canUndo ?? false)
        let newCanRedo = manager?.canRedo ?? false
        if canUndo != newCanUndo {
            canUndo = newCanUndo
        }
        if canRedo != newCanRedo {
            canRedo = newCanRedo
        }
    }

    func undo() {
        if canUndoInsertion {
            undoInsertion()
            return
        }
        if let canvas, !canvas.isFirstResponder {
            canvas.becomeFirstResponder()
        }
        canvas?.undoManager?.undo()
        refreshUndoState()
    }

    func redo() {
        if let canvas, !canvas.isFirstResponder {
            canvas.becomeFirstResponder()
        }
        canvas?.undoManager?.redo()
        refreshUndoState()
    }

    /// Appends handwriting below the existing ink and remembers how to undo
    /// exactly that change.
    func insert(_ strokes: [HandwritingStroke]) {
        guard let canvas, !strokes.isEmpty else { return }

        let inkColor = (canvas.tool as? PKInkingTool)?.ink.color ?? UIColor.label
        let padding: CGFloat = 24
        let existingBounds = canvas.drawing.bounds
        let offset = canvas.drawing.strokes.isEmpty
            ? CGPoint(x: padding, y: padding)
            : CGPoint(x: padding, y: max(existingBounds.maxY, 0) + padding)

        let inserted = PencilKitAdapter.pencilStrokes(
            from: strokes,
            inkColor: inkColor,
            in: offset
        )
        guard !inserted.isEmpty else { return }

        let previous = canvas.drawing
        canvas.drawing = PKDrawing(strokes: previous.strokes + inserted)
        insertion = Insertion(
            previousDrawing: previous,
            strokeCount: canvas.drawing.strokes.count,
            resultData: canvas.drawing.dataRepresentation()
        )
        canUndoInsertion = true
        refreshUndoState()
        canvas.updateExtent()

        let insertedBounds = inserted.reduce(CGRect.null) { $0.union($1.renderBounds) }
        if !insertedBounds.isNull {
            canvas.scrollRectToVisible(insertedBounds.insetBy(dx: -20, dy: -20), animated: true)
        }
    }

    /// Called by the canvas delegate after any drawing change. A different
    /// stroke count means someone drew, erased, or undid something since the
    /// insertion, so the insertion is no longer the last change.
    func drawingDidChange() {
        guard let canvas else { return }
        if let insertion, canvas.drawing.strokes.count != insertion.strokeCount {
            clearInsertionUndo()
        }
        refreshUndoState()
    }

    func undoInsertion() {
        guard let canvas, let insertion else { return }
        guard canvas.drawing.strokes.count == insertion.strokeCount,
              canvas.drawing.dataRepresentation() == insertion.resultData else {
            clearInsertionUndo()
            return
        }
        canvas.drawing = insertion.previousDrawing
        clearInsertionUndo()
        canvas.updateExtent()
    }

    private func clearInsertionUndo() {
        insertion = nil
        canUndoInsertion = false
        refreshUndoState()
    }
}

private struct PencilCanvasRepresentable: UIViewRepresentable {
    let noteID: UUID
    let drawingData: Data?
    let toolPickerRequest: UUID?
    let toolPickerHideRequest: UUID?
    let controller: InkCanvasController
    let onDrawingChanged: (UUID, Data?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> DrawingCanvasView {
        let canvas = DrawingCanvasView()
        canvas.delegate = context.coordinator
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.alwaysBounceVertical = false
        canvas.alwaysBounceHorizontal = false
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
        canvas.tool = PKInkingTool(.pen, color: .label, width: 3)
        canvas.accessibilityLabel = "Drawing area"
        canvas.accessibilityHint = "Draw with Apple Pencil or your finger. Use the PencilKit tool palette to change tools and colors."

        let coordinator = context.coordinator
        coordinator.currentID = noteID
        coordinator.onDrawingChanged = onDrawingChanged
        coordinator.load(drawingData, into: canvas)
        controller.attach(canvas)
        return canvas
    }

    func updateUIView(_ canvas: DrawingCanvasView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.currentID != noteID {
            coordinator.persist(canvas.drawing, for: coordinator.currentID, deferUpdate: true)
            controller.prepareForNoteChange()
            coordinator.currentID = noteID
            coordinator.lastEmittedData = nil
            coordinator.load(drawingData, into: canvas)
            controller.refreshUndoState()
        } else if drawingData != coordinator.lastEmittedData,
                  drawingData != coordinator.lastLoadedData {
            coordinator.load(drawingData, into: canvas)
            controller.refreshUndoState()
        }
        coordinator.onDrawingChanged = onDrawingChanged
        if let toolPickerRequest, toolPickerRequest != coordinator.lastToolPickerRequest {
            coordinator.lastToolPickerRequest = toolPickerRequest
            coordinator.showPicker(for: canvas)
        }
        if let toolPickerHideRequest, toolPickerHideRequest != coordinator.lastToolPickerHideRequest {
            coordinator.lastToolPickerHideRequest = toolPickerHideRequest
            coordinator.hidePicker(for: canvas)
        }
    }

    static func dismantleUIView(_ canvas: DrawingCanvasView, coordinator: Coordinator) {
        coordinator.persist(canvas.drawing, for: coordinator.currentID, deferUpdate: true)
        coordinator.picker?.setVisible(false, forFirstResponder: canvas)
        coordinator.picker?.removeObserver(canvas)
        coordinator.controller.detach(canvas)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let controller: InkCanvasController
        var currentID: UUID?
        var onDrawingChanged: ((UUID, Data?) -> Void)?
        var lastLoadedData: Data?
        var lastEmittedData: Data?
        var lastToolPickerRequest: UUID?
        var lastToolPickerHideRequest: UUID?
        var picker: PKToolPicker?
        private var isLoadingDrawing = false

        init(controller: InkCanvasController) {
            self.controller = controller
        }

        func showPicker(for canvas: PKCanvasView) {
            guard canvas.window != nil else { return }
            if picker == nil {
                picker = PKToolPicker()
                picker?.addObserver(canvas)
            }
            guard let picker else { return }
            if !canvas.isFirstResponder { canvas.becomeFirstResponder() }
            picker.setVisible(true, forFirstResponder: canvas)
            controller.refreshUndoState()
        }

        func hidePicker(for canvas: PKCanvasView) {
            picker?.setVisible(false, forFirstResponder: canvas)
            if canvas.isFirstResponder { canvas.resignFirstResponder() }
        }

        func load(_ data: Data?, into canvas: DrawingCanvasView) {
            isLoadingDrawing = true
            defer { isLoadingDrawing = false }
            if let data, let drawing = try? PKDrawing(data: data) {
                canvas.drawing = drawing
                lastLoadedData = data
            } else {
                canvas.drawing = PKDrawing()
                lastLoadedData = nil
            }
            // Loading a different note invalidates any undo history from the
            // previous note's ink.
            canvas.undoManager?.removeAllActions()
            lastEmittedData = nil
            canvas.updateExtent()
        }

        func persist(_ drawing: PKDrawing, for id: UUID?, deferUpdate: Bool = false) {
            guard let id, let onDrawingChanged else { return }
            let data = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
            guard data != (lastEmittedData ?? lastLoadedData) else { return }
            lastEmittedData = data
            lastLoadedData = data
            if deferUpdate {
                DispatchQueue.main.async { onDrawingChanged(id, data) }
            } else {
                onDrawingChanged(id, data)
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isLoadingDrawing else { return }
            (canvasView as? DrawingCanvasView)?.updateExtent()
            controller.drawingDidChange()
            persist(canvasView.drawing, for: currentID)
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            if !canvasView.isFirstResponder {
                canvasView.becomeFirstResponder()
            }
            controller.syncToolFromCanvas()
            controller.refreshUndoState()
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            controller.syncToolFromCanvas()
            controller.refreshUndoState()
        }
    }
}

private final class DrawingCanvasView: PKCanvasView {
    override func layoutSubviews() {
        super.layoutSubviews()
        updateExtent()
    }

    func updateExtent() {
        let ink = drawing.bounds
        let paperSize = CGSize(
            width: max(bounds.width, drawing.strokes.isEmpty ? 0 : ink.maxX + 20),
            height: max(bounds.height, drawing.strokes.isEmpty ? 0 : ink.maxY + 28)
        )
        if contentSize != paperSize { contentSize = paperSize }
    }
}

private struct InkRecognitionSheet: View {
    let drawingData: Data
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if let failure {
                    ContentUnavailableView("Recognition failed", systemImage: "text.viewfinder", description: Text(failure))
                } else if let text, !text.isEmpty {
                    TextEditor(text: Binding(get: { text }, set: { self.text = $0 }))
                        .padding(16)
                        .accessibilityLabel("Recognized text")
                } else if text != nil {
                    ContentUnavailableView("No text recognized", systemImage: "scribble")
                } else {
                    ProgressView("Recognizing handwriting…")
                }
            }
            .navigationTitle("Recognized text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Copy") { UIPasteboard.general.string = text }
                        .disabled(text?.isEmpty != false)
                }
            }
        }
        .task { await recognize() }
    }

    @MainActor
    private func recognize() async {
        do {
            let drawing = try PKDrawing(data: drawingData)
            guard !drawing.strokes.isEmpty else {
                text = ""
                return
            }
            let rect = drawing.bounds.insetBy(dx: -12, dy: -12)
            let scale = min(3, 2560 / max(rect.width, rect.height, 1))
            let bitmapSize = CGSize(width: ceil(rect.width * scale), height: ceil(rect.height * scale))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let ink = drawing.image(from: rect, scale: scale)
            let image = UIGraphicsImageRenderer(size: bitmapSize, format: format).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: bitmapSize))
                ink.draw(in: CGRect(origin: .zero, size: bitmapSize))
            }
            guard let cgImage = image.cgImage else {
                failure = "The drawing could not be rendered."
                return
            }

            let recognized = try await Task.detached(priority: .userInitiated) {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                try VNImageRequestHandler(cgImage: cgImage).perform([request])
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }.value
            if !Task.isCancelled { text = recognized }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
