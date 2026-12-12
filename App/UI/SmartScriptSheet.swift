import PencilKit
import SwiftUI
import UIKit

/// Lets a person type text, preview it as synthesized handwriting, tune the
/// style, and insert the result into the note's drawing.
///
/// Nothing is written to the canvas while this sheet is open: the synthesized
/// strokes are handed back exactly once, through `onInsert`, when the person
/// taps Insert.
struct SmartScriptSheet: View {
    /// The ink currently on the note, used by "Match My Handwriting".
    let drawing: PKDrawing
    /// Width, in points, that synthesized writing is laid out for. The preview
    /// uses the sheet's measured width once it is known.
    var writingWidth: CGFloat = 520
    let onInsert: ([HandwritingStroke]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var style = HandwritingStyleProfile.default
    @State private var engine: SkeletonHandwritingEngine?
    @State private var matchFeedback: MatchFeedback?
    @State private var didInsert = false
    @State private var showsStyle = false
    @State private var previewWidth: CGFloat = 0
    @FocusState private var textFocused: Bool

    private enum MatchFeedback: Equatable {
        case matched
        case noInk
    }

    /// Horizontal padding between the paper edge and the writing.
    private static let paperInset: CGFloat = 16

    var body: some View {
        let strokes = synthesizedStrokes(for: effectiveWritingWidth)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    textEntry
                    previewPaper(strokes: strokes)
                    presetPicker
                    matchSection
                    styleDisclosure
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Smart Script")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                insertBar(strokes: strokes)
            }
        }
        .task {
            if engine == nil {
                engine = SkeletonHandwritingEngine()
            }
            textFocused = true
        }
    }

    // MARK: - Text entry

    private var textEntry: some View {
        TextField("Type what you want to write", text: $text, axis: .vertical)
            .font(.body)
            .lineLimit(1...4)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            }
            .focused($textFocused)
            .submitLabel(.done)
            .accessibilityLabel("Text to write")
    }

    // MARK: - Preview

    /// Lined paper with the synthesized writing drawn at natural size. The
    /// rules use the same first baseline and line step as the synthesizer, so
    /// the ink sits on the lines instead of floating between them.
    private func previewPaper(strokes: [HandwritingStroke]) -> some View {
        let metrics = lineMetrics
        let inkBounds = HandwritingGeometry.bounds(of: strokes)
        let inkBottom = strokes.isEmpty ? 0 : max(inkBounds.maxY, 0)
        let minimumBottom = metrics.first + metrics.step * 4
        let height = max(
            240,
            Self.paperInset + max(inkBottom, minimumBottom) + 20
        )

        return ZStack {
            Canvas { context, size in
                Self.drawPaper(
                    in: &context,
                    size: size,
                    firstLine: Self.paperInset + metrics.first,
                    lineStep: metrics.step
                )
                Self.draw(
                    strokes,
                    in: &context,
                    origin: CGPoint(x: Self.paperInset, y: Self.paperInset)
                )
            }

            if trimmedText.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.cursor")
                        .font(.title2)
                    Text("Type text to see it in your handwriting")
                        .font(.subheadline)
                }
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            } else if engine == nil {
                ProgressView()
            } else if strokes.isEmpty {
                Text("Nothing to preview for this text")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: PreviewWidthKey.self,
                    value: proxy.size.width
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.06), radius: 6, y: 3)
        .onPreferenceChange(PreviewWidthKey.self) { width in
            if width > 0, abs(width - previewWidth) > 0.5 {
                previewWidth = width
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Handwriting preview")
        .accessibilityValue(trimmedText.isEmpty ? "Empty" : trimmedText)
    }

    private var lineMetrics: (first: CGFloat, step: CGFloat) {
        let em = engine?.fontSize ?? 24
        let scale = max(style.scale, 0.3)
        return (em * scale, em * 1.35 * scale)
    }

    private var effectiveWritingWidth: CGFloat {
        let measured = previewWidth > 0
            ? previewWidth - Self.paperInset * 2
            : writingWidth
        return max(measured, 240)
    }

    // MARK: - Presets

    private var presetPicker: some View {
        HStack(spacing: 8) {
            ForEach(HandwritingPreset.allCases, id: \.self) { preset in
                let isSelected = preset.matches(style)
                Button {
                    withAnimation(.snappy) {
                        style = preset.apply(to: style)
                    }
                } label: {
                    Text(preset.title)
                        .font(.system(
                            .subheadline,
                            design: .default,
                            weight: isSelected ? .semibold : .regular
                        ))
                        .foregroundStyle(isSelected ? Color.black : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            isSelected
                                ? Color.yellow
                                : Color(uiColor: .secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    isSelected
                                        ? Color.yellow
                                        : Color.primary.opacity(0.1),
                                    lineWidth: 1
                                )
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(preset.title) handwriting")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Matching

    private var matchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                matchHandwriting()
            } label: {
                Label("Match My Handwriting", systemImage: "wand.and.stars")
                    .font(.system(.body, design: .default, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(.primary)

            if matchFeedback == .matched {
                Text("Style updated from the ink on this note.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if matchFeedback == .noInk {
                Text("There is no ink on this note yet. Draw something first, then match.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Style

    private var styleDisclosure: some View {
        DisclosureGroup(isExpanded: $showsStyle) {
            HandwritingStyleView(style: $style)
                .padding(.top, 14)
        } label: {
            Label("Handwriting Style", systemImage: "slider.horizontal.3")
                .font(.system(.headline))
        }
    }

    // MARK: - Insert bar

    private func insertBar(strokes: [HandwritingStroke]) -> some View {
        HStack(spacing: 16) {
            Button("Cancel") {
                dismiss()
            }
            .font(.body)
            .foregroundStyle(.primary)

            Spacer(minLength: 0)

            Button {
                insert(strokes)
            } label: {
                Text("Insert")
                    .font(.system(.body, design: .default, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 30)
                    .padding(.vertical, 11)
                    .background(Color.yellow, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(strokes.isEmpty || didInsert)
            .opacity(strokes.isEmpty || didInsert ? 0.45 : 1)
            .accessibilityHint("Adds the handwriting to the note")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)
                .allowsHitTesting(false)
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

    // MARK: - Drawing

    /// Draws the lined paper behind the writing.
    private static func drawPaper(
        in context: inout GraphicsContext,
        size: CGSize,
        firstLine: CGFloat,
        lineStep: CGFloat
    ) {
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .color(paperColor)
        )

        let step = max(lineStep, 1)
        var y = firstLine
        while y < size.height {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(line, with: .color(ruleColor), lineWidth: 0.75)
            y += step
        }
    }

    /// Draws the synthesized strokes at natural size, so one point of
    /// handwriting occupies one point in the preview.
    private static func draw(
        _ strokes: [HandwritingStroke],
        in context: inout GraphicsContext,
        origin: CGPoint
    ) {
        guard !strokes.isEmpty else { return }

        context.translateBy(x: origin.x, y: origin.y)

        for stroke in strokes where stroke.points.count > 1 {
            var path = Path()
            path.move(to: stroke.points[0].cgPoint)
            for point in stroke.points.dropFirst() {
                path.addLine(to: point.cgPoint)
            }
            context.stroke(
                path,
                with: .color(inkColor),
                style: StrokeStyle(
                    lineWidth: max(stroke.width, 0.5),
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
    }

    private static var paperColor: Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor(red: 0.13, green: 0.13, blue: 0.14, alpha: 1)
            }
            return UIColor(red: 0.996, green: 0.976, blue: 0.902, alpha: 1)
        })
    }

    private static var ruleColor: Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                return UIColor.white.withAlphaComponent(0.14)
            }
            return UIColor(red: 0.70, green: 0.66, blue: 0.52, alpha: 0.55)
        })
    }

    private static var inkColor: Color {
        Color(uiColor: .label)
    }
}

/// The three starting points for the style chips. Each preset keeps the
/// person's chosen pen width and only changes the shape parameters.
private enum HandwritingPreset: String, CaseIterable {
    case print = "Print"
    case natural = "Natural"
    case cursive = "Cursive"

    var title: String { rawValue }

    func apply(to style: HandwritingStyleProfile) -> HandwritingStyleProfile {
        var updated = style
        switch self {
        case .print:
            updated.slant = 0.02
            updated.scale = 1
            updated.spacing = 1.05
            updated.baselineJitter = 0.5
            updated.cursive = 0
        case .natural:
            updated.slant = HandwritingStyleProfile.default.slant
            updated.scale = HandwritingStyleProfile.default.scale
            updated.spacing = HandwritingStyleProfile.default.spacing
            updated.baselineJitter = HandwritingStyleProfile.default.baselineJitter
            updated.cursive = HandwritingStyleProfile.default.cursive
        case .cursive:
            updated.slant = 0.24
            updated.scale = 1
            updated.spacing = 0.92
            updated.baselineJitter = 0.3
            updated.cursive = 0.85
        }
        return updated
    }

    func matches(_ style: HandwritingStyleProfile) -> Bool {
        let preset = apply(to: style)
        let epsilon: CGFloat = 0.005
        return abs(style.slant - preset.slant) < epsilon
            && abs(style.scale - preset.scale) < epsilon
            && abs(style.spacing - preset.spacing) < epsilon
            && abs(style.baselineJitter - preset.baselineJitter) < epsilon
            && abs(style.cursive - preset.cursive) < epsilon
    }
}

private struct PreviewWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
