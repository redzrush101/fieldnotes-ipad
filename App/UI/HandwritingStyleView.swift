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
            HStack {
                Text("Style")
                    .font(.headline)
                Spacer()
                Button("Reset") {
                    style = .default
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(style == .default)
                .accessibilityHint("Restores the default handwriting style")
            }

            slider(
                "Slant",
                value: $style.slant,
                in: -0.6...1.0,
                label: String(format: "%.2f rad", Double(style.slant))
            )
            slider(
                "Scale",
                value: $style.scale,
                in: 0.5...2.5,
                label: String(format: "%.2f×", Double(style.scale))
            )
            slider(
                "Spacing",
                value: $style.spacing,
                in: 0.5...2.0,
                label: String(format: "%.2f×", Double(style.spacing))
            )
            slider(
                "Cursive",
                value: $style.cursive,
                in: 0...1,
                label: String(format: "%.0f%%", Double(style.cursive) * 100)
            )
            slider(
                "Stroke width",
                value: $style.strokeWidth,
                in: 0.5...12,
                label: String(format: "%.1f pt", Double(style.strokeWidth))
            )
        }
    }

    private func slider(
        _ title: String,
        value: Binding<CGFloat>,
        in range: ClosedRange<CGFloat>,
        label: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(label)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)

            Slider(value: value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(label)
        }
    }
}
