import PencilKit
import SwiftUI

/// A persistent PencilKit surface. The representable flushes the outgoing note
/// before loading another note's drawing, so a fast selection change cannot
/// write the old canvas into the newly selected note.
struct InkCanvas: View {
    let noteID: UUID
    let drawingData: Data?
    let onDrawingChanged: (UUID, Data?) -> Void
    @State private var toolPickerRequest: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Sketch", systemImage: "scribble")
                    .font(.headline)
                Spacer()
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
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .accessibilityLabel("Drawing canvas")
        }
    }
}

private struct PencilCanvasRepresentable: UIViewRepresentable {
    let noteID: UUID
    let drawingData: Data?
    let toolPickerRequest: UUID?
    let onDrawingChanged: (UUID, Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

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
        canvas.accessibilityLabel = "Drawing area"
        canvas.accessibilityHint = "Draw with Apple Pencil or your finger. Use the PencilKit tool palette to change tools and colors."

        let coordinator = context.coordinator
        coordinator.currentID = noteID
        coordinator.onDrawingChanged = onDrawingChanged
        coordinator.load(drawingData, into: canvas)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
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

    static func dismantleUIView(_ canvas: PKCanvasView, coordinator: Coordinator) {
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

        func load(_ data: Data?, into canvas: PKCanvasView) {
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
            persist(canvasView.drawing, for: currentID)
        }
    }
}
