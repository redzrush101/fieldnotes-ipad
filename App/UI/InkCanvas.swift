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
    @State private var recognizesInk = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Sketch", systemImage: "scribble")
                    .font(.headline)
                Spacer()
                if drawingData != nil {
                    Button("Recognize handwriting", systemImage: "text.viewfinder") {
                        recognizesInk = true
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                }
                Button("Drawing tools", systemImage: "pencil.tip") {
                    toolPickerRequest = UUID()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
            }

            PencilCanvasRepresentable(
                noteID: noteID,
                drawingData: drawingData,
                toolPickerRequest: toolPickerRequest,
                onDrawingChanged: onDrawingChanged
            )
            .frame(height: 320)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .accessibilityLabel("Drawing canvas")
        }
        .sheet(isPresented: $recognizesInk) {
            if let drawingData {
                InkRecognitionSheet(drawingData: drawingData)
            }
        }
    }
}

private struct PencilCanvasRepresentable: UIViewRepresentable {
    let noteID: UUID
    let drawingData: Data?
    let toolPickerRequest: UUID?
    let onDrawingChanged: (UUID, Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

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
        canvas.accessibilityLabel = "Drawing area"
        canvas.accessibilityHint = "Draw with Apple Pencil or your finger. Use the PencilKit tool palette to change tools and colors."

        let coordinator = context.coordinator
        coordinator.currentID = noteID
        coordinator.onDrawingChanged = onDrawingChanged
        coordinator.load(drawingData, into: canvas)
        return canvas
    }

    func updateUIView(_ canvas: DrawingCanvasView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.currentID != noteID {
            coordinator.persist(canvas.drawing, for: coordinator.currentID, deferUpdate: true)
            coordinator.currentID = noteID
            coordinator.lastEmittedData = nil
            coordinator.load(drawingData, into: canvas)
        } else if drawingData != coordinator.lastEmittedData,
                  drawingData != coordinator.lastLoadedData {
            coordinator.load(drawingData, into: canvas)
        }
        coordinator.onDrawingChanged = onDrawingChanged
        if let toolPickerRequest, toolPickerRequest != coordinator.lastToolPickerRequest {
            coordinator.lastToolPickerRequest = toolPickerRequest
            coordinator.showPicker(for: canvas)
        }
    }

    static func dismantleUIView(_ canvas: DrawingCanvasView, coordinator: Coordinator) {
        coordinator.persist(canvas.drawing, for: coordinator.currentID, deferUpdate: true)
        coordinator.picker?.setVisible(false, forFirstResponder: canvas)
        coordinator.picker?.removeObserver(canvas)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var currentID: UUID?
        var onDrawingChanged: ((UUID, Data?) -> Void)?
        var lastLoadedData: Data?
        var lastEmittedData: Data?
        var lastToolPickerRequest: UUID?
        var picker: PKToolPicker?
        private var isLoadingDrawing = false

        func showPicker(for canvas: PKCanvasView) {
            guard canvas.window != nil else { return }
            if picker == nil {
                picker = PKToolPicker()
                picker?.addObserver(canvas)
            }
            guard let picker else { return }
            if !canvas.isFirstResponder { canvas.becomeFirstResponder() }
            picker.setVisible(true, forFirstResponder: canvas)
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
            persist(canvasView.drawing, for: currentID)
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
