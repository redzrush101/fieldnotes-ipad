import PencilKit
import SwiftUI

/// Lets a person type text, preview it as synthesized handwriting, tune the
/// style, and insert the result into the note's drawing.
///
/// Nothing is written to the canvas while this sheet is open: the synthesized
/// strokes are handed back exactly once, through `onInsert`, when the person
/// taps Insert.
struct SmartScriptSheet: View {
    /// The ink currently on the note, used by "Match my handwriting".
    let drawing: PKDrawing
    /// Width, in points, that synthesized writing is laid out for. The preview
    /// scales the result down to fit while keeping the same line breaks.
    var writingWidth: CGFloat = 520
    let onInsert: ([HandwritingStroke]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var style = HandwritingStyleProfile.default
    @State private var engine: SkeletonHandwritingEngine?
    @State private var matchFeedback: MatchFeedback?
    @State private var didInsert = false
    @FocusState private var textFocused: Bool

    private enum MatchFeedback: Equatable {
        case matched
        case noInk
    }

    var body: some View {
        let strokes = synthesizedStrokes(for: writingWidth)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    previewCard(strokes: strokes)
                    textEntry
                    matchSection
                    HandwritingStyleView(style: $style)
                }
                .padding(20)
            }
            .navigationTitle("Smart Script")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Insert") {
                        insert(strokes)
                    }
                    .disabled(strokes.isEmpty || didInsert)
                }
            }
        }
        .task {
            if engine == nil {
                engine = SkeletonHandwritingEngine()
            }
            textFocused = true
        }
    }

    // MARK: - Sections

    private func previewCard(strokes: [HandwritingStroke]) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(uiColor: .secondarySystemGroupedBackground))

            Canvas { context, size in
                Self.draw(strokes, in: &context, size: size)
            }
            .padding(1)

            if trimmedText.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.cursor")
                        .font(.title2)
                    Text("Type text to preview it")
                        .font(.subheadline)
                }
                .foregroundStyle(.tertiary)
            } else if engine == nil {
                ProgressView()
            } else if strokes.isEmpty {
                Text("Nothing to preview for this text")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 220)
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Handwriting preview")
    }

    private var textEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Text")
                .font(.headline)
            TextField("Type what you want to write", text: $text, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .focused($textFocused)
                .accessibilityLabel("Text to write")
        }
    }

    private var matchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                matchHandwriting()
            } label: {
                Label("Match my handwriting", systemImage: "scribble")
            }
            .buttonStyle(.bordered)

            if matchFeedback == .matched {
                Text("Style updated from the ink on this note.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if matchFeedback == .noInk {
                Text("There is no ink on the canvas yet. Draw something first, then match.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Actions

    private func matchHandwriting() {
        let ink = PencilKitAdapter.handwritingStrokes(from: drawing)
        guard !ink.isEmpty else {
            matchFeedback = .noInk
            return
        }
        style = HandwritingStyleEstimator.estimate(from: ink)
        matchFeedback = .matched
    }

    private func insert(_ strokes: [HandwritingStroke]) {
        // The sheet can only insert once; the canvas never receives partial
        // previews while the sheet is still open.
        guard !didInsert, !strokes.isEmpty else { return }
        didInsert = true
        onInsert(strokes)
        dismiss()
    }

    // MARK: - Synthesis

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func synthesizedStrokes(for width: CGFloat) -> [HandwritingStroke] {
        guard !trimmedText.isEmpty, let engine, width > 0 else { return [] }
        return engine.strokes(for: text, in: width, style: style)
    }

    // MARK: - Preview drawing

    /// Fits the synthesized strokes into the preview and draws them like ink.
    private static func draw(
        _ strokes: [HandwritingStroke],
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        guard !strokes.isEmpty else { return }

        let inset: CGFloat = 16
        let available = CGSize(
            width: max(size.width - inset * 2, 1),
            height: max(size.height - inset * 2, 1)
        )
        let bounds = HandwritingGeometry.bounds(of: strokes)
        guard bounds.width > 0, bounds.height > 0 else { return }

        let fit = min(
            1,
            min(available.width / bounds.width, available.height / bounds.height)
        )
        context.translateBy(
            x: inset + (available.width - bounds.width * fit) / 2,
            y: inset + (available.height - bounds.height * fit) / 2
        )
        context.scaleBy(x: fit, y: fit)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)

        for stroke in strokes where stroke.points.count > 1 {
            var path = Path()
            path.move(to: stroke.points[0].cgPoint)
            for point in stroke.points.dropFirst() {
                path.addLine(to: point.cgPoint)
            }
            context.stroke(
                path,
                with: .color(.primary),
                style: StrokeStyle(
                    lineWidth: max(stroke.width, 0.5),
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
    }
}
