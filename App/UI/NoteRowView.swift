import SwiftUI

/// One row in the notes list, styled after Apple Notes: a bold title, a
/// date-and-preview line, an optional folder line and any tags.
struct NoteRowView: View {
    let note: Note
    let snippet: String
    var folderName: String?

    private var displayTitle: String {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Note" : trimmed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(displayTitle)
                    .font(.headline.weight(.bold))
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
                Text(NoteDateText.listDate(for: note.updatedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                if !snippet.isEmpty {
                    Text(snippet)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let folderName {
                Label(folderName, systemImage: "folder")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }

            if !note.tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(note.tags.prefix(3).enumerated()), id: \.offset) { _, tag in
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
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
        .padding(.vertical, 6)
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
            return "Today \(date.formatted(date: .omitted, time: .shortened))"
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
