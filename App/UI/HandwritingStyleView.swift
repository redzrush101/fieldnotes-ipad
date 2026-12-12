import Foundation
import SwiftUI

/// Sliders for the adjustable parts of a `HandwritingStyleProfile`.
///
/// Every slider shows its current numeric value, and the reset button
/// restores the neutral default style (including the values that are not
/// exposed as sliders, such as baseline jitter).
struct HandwritingStyleView: View {
    @Binding var style: HandwritingStyleProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Fine Tuning")
                    .font(.system(.subheadline, design: .default, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.snappy) {
                        style = .default
                    }
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .font(.system(.subheadline, design: .default, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(style == .default ? Color.secondary : Color.primary)
                .disabled(style == .default)
                .accessibilityLabel("Reset handwriting style")
                .accessibilityHint("Restores the default handwriting style")
            }

            slider(
                "Slant",
                value: $style.slant,
                in: -0.6...0.8,
                readout: String(format: "%.2f rad", Double(style.slant))
            )
            slider(
                "Scale",
                value: $style.scale,
                in: 0.5...2.5,
                readout: String(format: "%.2f×", Double(style.scale))
            )
            slider(
                "Spacing",
                value: $style.spacing,
                in: 0.5...2.0,
                readout: String(format: "%.2f×", Double(style.spacing))
            )
            slider(
                "Cursive",
                value: $style.cursive,
                in: 0...1,
                readout: String(format: "%.0f%%", Double(style.cursive) * 100)
            )
            slider(
                "Stroke width",
                value: $style.strokeWidth,
                in: 0.5...12,
                readout: String(format: "%.1f pt", Double(style.strokeWidth))
            )
        }
    }

    private func slider(
        _ title: String,
        value: Binding<CGFloat>,
        in range: ClosedRange<CGFloat>,
        readout: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(.subheadline))
                Spacer(minLength: 8)
                Text(readout)
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 64, alignment: .trailing)
            }

            Slider(value: value, in: range)
                .tint(.accentColor)
                .accessibilityLabel(title)
                .accessibilityValue(readout)
        }
    }
}
