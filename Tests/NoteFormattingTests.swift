import XCTest
@testable import Fieldnotes

final class NoteFormattingTests: XCTestCase {
    // MARK: - Tags

    func testTagsAreExtractedInOrderWithoutDuplicates() {
        let text = "Along the ridge #field and down by the #river-2. Back to #Field. #2026"
        XCTAssertEqual(NoteFormatting.tags(in: text), ["field", "river-2", "2026"])
    }

    func testTagExtractionIgnoresBareHashesEmbeddedHashesAndURLFragments() {
        XCTAssertEqual(NoteFormatting.tags(in: "# heading"), [])
        XCTAssertEqual(NoteFormatting.tags(in: "a#b ##double"), [])
        XCTAssertEqual(NoteFormatting.tags(in: "https://example.com/page#section"), [])
    }

    func testTagExtractionHandlesPunctuationAndTrailingHyphens() {
        XCTAssertEqual(NoteFormatting.tags(in: "(#parenthesized) #trailing-"), ["parenthesized", "trailing"])
    }

    func testUnicodeTagsAreSupported() {
        XCTAssertEqual(NoteFormatting.tags(in: "#café #日本語 #_under"), ["café", "日本語", "_under"])
    }

    // MARK: - Checklist summary

    func testChecklistSummaryCoversEmptyPartialAndCompleteLists() {
        XCTAssertEqual(NoteFormatting.checklistSummary([]), "No checklist items")

        let none = [ChecklistItem(text: "A"), ChecklistItem(text: "B")]
        XCTAssertEqual(NoteFormatting.checklistSummary(none), "2 items")

        let partial = [
            ChecklistItem(text: "A", isChecked: true),
            ChecklistItem(text: "B"),
            ChecklistItem(text: "C")
        ]
        XCTAssertEqual(NoteFormatting.checklistSummary(partial), "1 of 3 complete")

        let complete = [
            ChecklistItem(text: "A", isChecked: true),
            ChecklistItem(text: "B", isChecked: true)
        ]
        XCTAssertEqual(NoteFormatting.checklistSummary(complete), "All 2 complete")
    }

    // MARK: - Markdown export

    func testMarkdownExportIncludesEverySection() {
        let note = Note(
            title: "Ridge walk",
            body: "Saw a fox at dawn.",
            drawingData: Data([0x01, 0x02]),
            tags: ["field", "river"],
            checklist: [
                ChecklistItem(text: "Fill water bottle", isChecked: true),
                ChecklistItem(text: "Pack map")
            ],
            attachments: [NoteAttachment(filename: "ridge.jpg", typeIdentifier: "public.jpeg")]
        )

        let expected = """
        # Ridge walk

        Tags: #field #river

        Saw a fox at dawn.

        ## Checklist
        - [x] Fill water bottle
        - [ ] Pack map

        ## Attachments
        - ridge.jpg

        ## Sketch
        ![Sketch](sketch.png)

        """

        XCTAssertEqual(NoteFormatting.markdown(for: note), expected)
    }

    func testMarkdownForAnEmptyNoteUsesAPlaceholderTitle() {
        XCTAssertEqual(NoteFormatting.markdown(for: Note()), "# Untitled note\n")
    }

    func testMarkdownOmitsEmptySectionsAndKeepsBodyText() {
        let note = Note(title: "  ", body: "  Only body text.  ")
        XCTAssertEqual(NoteFormatting.markdown(for: note), "# Untitled note\n\nOnly body text.\n")
    }

    // MARK: - Snippet

    func testSnippetCollapsesWhitespace() {
        XCTAssertEqual(
            NoteFormatting.snippet(from: "  Line one\n\nLine two\t and more  "),
            "Line one Line two and more"
        )
    }

    func testSnippetTruncatesWithEllipsis() {
        let long = String(repeating: "a", count: 50)
        let snippet = NoteFormatting.snippet(from: long, limit: 10)
        XCTAssertEqual(snippet, "aaaaaaaaa…")
        XCTAssertEqual(snippet.count, 10)
    }

    func testSnippetHandlesEmptyText() {
        XCTAssertEqual(NoteFormatting.snippet(from: ""), "")
    }

    // MARK: - Export file names

    func testExportBaseNameSanitizesPathCharacters() {
        XCTAssertEqual(NoteFormatting.exportBaseName(for: Note(title: "Ridge walk")), "Ridge walk")
        XCTAssertEqual(NoteFormatting.exportBaseName(for: Note()), "Untitled note")
        XCTAssertEqual(
            NoteFormatting.exportBaseName(for: Note(title: "Field/Notes: 2026")),
            "Field-Notes- 2026"
        )
    }
}
