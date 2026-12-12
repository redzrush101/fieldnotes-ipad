import SwiftUI
import UIKit

/// A chip editor for the note's tags. Suggestions come from tags stored on
/// other notes and from hashtags written in their bodies.
struct TagsEditorView: View {
    @Environment(NotebookStore.self) private var notebook
    let noteID: UUID

    @State private var newTag = ""

    init(noteID: UUID) {
        self.noteID = noteID
    }

    private var tags: [String] {
        notebook.note(id: noteID)?.tags ?? []
    }

    private var suggestions: [String] {
        let existing = Set(tags.map { $0.lowercased() })
        var seen = existing
        var result: [String] = []

        for note in notebook.notes where note.deletedAt == nil {
            for tag in note.tags + NoteFormatting.tags(in: note.body) {
                let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let key = trimmed.lowercased()
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                result.append(trimmed)
            }
        }

        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var normalizedNewTag: String {
        var tag = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        while tag.hasPrefix("#") { tag.removeFirst() }
        return tag.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var suggestionPreview: [String] {
        Array(suggestions.prefix(16))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if tags.isEmpty {
                Text("No tags yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ChipFlowLayout(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        chip(for: tag)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Add tag", text: $newTag)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { add(normalizedNewTag) }
                    .padding(.vertical, 6)
                Button("Add") { add(normalizedNewTag) }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(
                        normalizedNewTag.isEmpty
                            ? Color.secondary
                            : Color(uiColor: .systemYellow)
                    )
                    .disabled(normalizedNewTag.isEmpty)
            }

            Divider()

            if !suggestionPreview.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Suggestions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)

                    ForEach(Array(suggestionPreview.enumerated()), id: \.offset) { index, tag in
                        Button {
                            add(tag)
                        } label: {
                            HStack(spacing: 10) {
                                Text("#\(tag)")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                Image(systemName: "plus.circle")
                                    .font(.footnote)
                                    .foregroundStyle(Color(uiColor: .systemYellow))
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add tag \(tag)")

                        if index < suggestionPreview.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func chip(for tag: String) -> some View {
        HStack(spacing: 4) {
            Text("#\(tag)")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
            Button {
                remove(tag)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove tag \(tag)")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color(uiColor: .systemYellow).opacity(0.20), in: Capsule())
    }

    private func add(_ raw: String) {
        var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while tag.hasPrefix("#") { tag.removeFirst() }
        tag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { return }
        guard !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else {
            newTag = ""
            return
        }
        notebook.setTags(tags + [tag], for: noteID)
        newTag = ""
    }

    private func remove(_ tag: String) {
        notebook.setTags(tags.filter { $0 != tag }, for: noteID)
    }
}

/// A minimal wrapping layout for chips, so tags flow across lines on narrow
/// and split-screen widths.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                widestRow = max(widestRow, x - spacing)
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        widestRow = max(widestRow, max(0, x - spacing))

        return CGSize(width: proposal.width ?? widestRow, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
