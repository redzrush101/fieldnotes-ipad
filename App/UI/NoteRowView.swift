import SwiftUI

/// One row in the notes list, styled after Apple Notes: a bold title, a
/// date-and-preview line in gray, an optional folder line and any tags.
struct NoteRowView: View {
    let note: Note
    let snippet: String
    var folderName: String?
    /// Locked notes keep their title but never show content in the list.
    var isLocked: Bool = false

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                if note.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                if isLocked {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Locked Note")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(NoteDateText.listDate(for: note.updatedAt))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    if !snippet.isEmpty {
                        Text(snippet)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .font(.subheadline)

            if let folderName {
                Text(folderName)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }

            if !isLocked && !note.tags.isEmpty {
                HStack(spacing: 5) {
                    ForEach(Array(note.tags.prefix(3).enumerated()), id: \.offset) { _, tag in
                        Text("#\(tag)")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(Color.accentColor)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                    if note.tags.count > 3 {
                        Text("+\(note.tags.count - 3)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A deliberately quiet empty state: a gray SF Symbol above a line of
/// secondary text, with no heavy card chrome.
struct NotesEmptyState: View {
    let title: String
    var systemImage: String = "note.text"
    var message: String?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .accessibilityElement(children: .combine)
    }
}

/// The date wording used throughout the list and trash. Notes shows the time
/// for today, a word for yesterday and this week, and a short date beyond that.
enum NoteDateText {
    static func listDate(
        for date: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        if calendar.isDateInToday(date) {
            // Notes shows just the time for today's notes.
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday"
        }
        if calendar.dateInterval(of: .weekOfYear, for: now)?.contains(date) == true {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }

    static func trashDate(
        for date: Date,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        "Deleted " + listDate(for: date, now: now, calendar: calendar)
    }
}
