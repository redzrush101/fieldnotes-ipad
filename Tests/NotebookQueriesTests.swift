import Foundation
import XCTest
@testable import Fieldnotes

final class NotebookQueriesTests: XCTestCase {
    private var directory: URL!
    private let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldnotesQueriesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
    }

    private func date(_ offset: TimeInterval) -> Date {
        referenceDate.addingTimeInterval(offset)
    }

    private struct StoredNotebookFixture: Codable {
        var notes: [Note]
        var folders: [NoteFolder]
    }

    /// The shape folders had before subfolders existed: no `parentID`.
    private struct LegacyFolderFixture: Codable {
        let id: UUID
        let name: String
    }

    private struct LegacyFoldersNotebookFixture: Codable {
        var notes: [Note]
        var folders: [LegacyFolderFixture]
    }

    /// Writes a notebook file with exact timestamps and loads it through the
    /// real store, so ordering assertions do not depend on wall-clock timing.
    @MainActor
    private func makeStore(
        notes: [Note] = [],
        folders: [NoteFolder] = []
    ) throws -> NotebookStore {
        let fixture = StoredNotebookFixture(notes: notes, folders: folders)
        let data = try JSONEncoder().encode(fixture)
        try data.write(to: directory.appendingPathComponent("notes.json"))
        return NotebookStore(directoryURL: directory)
    }

    // MARK: - Ordering

    @MainActor
    func testVisibleNotesPutsPinnedFirstThenMostRecentlyUpdated() throws {
        let pinnedOld = Note(title: "Pinned old", updatedAt: date(10), isPinned: true)
        let newest = Note(title: "Newest", updatedAt: date(30))
        let oldest = Note(title: "Oldest", updatedAt: date(20))
        let store = try makeStore(notes: [oldest, pinnedOld, newest])

        XCTAssertEqual(
            store.visibleNotes(in: nil).map(\.title),
            ["Pinned old", "Newest", "Oldest"]
        )
        XCTAssertEqual(store.pinnedNotes(in: nil).map(\.title), ["Pinned old"])
    }

    @MainActor
    func testPinnedNotesRespectFolderScope() throws {
        let folder = NoteFolder(name: "Field")
        let pinnedInFolder = Note(
            title: "Pinned",
            updatedAt: date(10),
            folderID: folder.id,
            isPinned: true
        )
        let pinnedOutside = Note(title: "Other", updatedAt: date(20), isPinned: true)
        let unpinned = Note(title: "Plain", updatedAt: date(30), folderID: folder.id)
        let store = try makeStore(
            notes: [pinnedInFolder, pinnedOutside, unpinned],
            folders: [folder]
        )

        XCTAssertEqual(store.pinnedNotes(in: folder.id).map(\.title), ["Pinned"])
        XCTAssertEqual(Set(store.pinnedNotes(in: nil).map(\.title)), ["Pinned", "Other"])
    }

    // MARK: - Folder filtering and counts

    @MainActor
    func testVisibleNotesFiltersByFolderAndExcludesTrashedNotes() throws {
        let fieldFolder = NoteFolder(name: "Field")
        let archiveFolder = NoteFolder(name: "Archive")
        let fieldNote = Note(title: "Field note", updatedAt: date(10), folderID: fieldFolder.id)
        let archiveNote = Note(title: "Archive note", updatedAt: date(20), folderID: archiveFolder.id)
        let unfiledNote = Note(title: "Unfiled note", updatedAt: date(30))
        let deletedNote = Note(
            title: "Deleted note",
            updatedAt: date(40),
            folderID: fieldFolder.id,
            deletedAt: date(50)
        )
        let store = try makeStore(
            notes: [fieldNote, archiveNote, unfiledNote, deletedNote],
            folders: [fieldFolder, archiveFolder]
        )

        XCTAssertEqual(store.visibleNotes(in: fieldFolder.id).map(\.title), ["Field note"])
        XCTAssertEqual(store.visibleNotes(in: archiveFolder.id).map(\.title), ["Archive note"])
        XCTAssertEqual(
            Set(store.visibleNotes(in: nil).map(\.title)),
            ["Field note", "Archive note", "Unfiled note"]
        )
        XCTAssertEqual(store.noteCount(in: fieldFolder.id), 1)
        XCTAssertEqual(store.noteCount(in: nil), 3)
        XCTAssertEqual(store.folderName(for: fieldNote), "Field")
        XCTAssertNil(store.folderName(for: unfiledNote))
    }

    // MARK: - Search

    @MainActor
    func testSearchMatchesTitleBodyAndTagsCaseInsensitively() throws {
        let folder = NoteFolder(name: "Field")
        let titleMatch = Note(title: "River Walk", updatedAt: date(30), folderID: folder.id)
        let bodyMatch = Note(
            title: "Morning",
            body: "Saw an Otter near the bank",
            updatedAt: date(20),
            folderID: folder.id
        )
        let tagMatch = Note(title: "Gear", updatedAt: date(10), tags: ["Field Kit"])
        let other = Note(title: "Shopping", body: "Milk", updatedAt: date(40), folderID: folder.id)
        let deleted = Note(title: "River old", updatedAt: date(50), deletedAt: date(60))
        let store = try makeStore(
            notes: [titleMatch, bodyMatch, tagMatch, other, deleted],
            folders: [folder]
        )

        XCTAssertEqual(store.search("river", in: nil).map(\.title), ["River Walk"])
        XCTAssertEqual(store.search("OTTER", in: nil).map(\.title), ["Morning"])
        XCTAssertEqual(store.search("field kit", in: nil).map(\.title), ["Gear"])
        XCTAssertEqual(store.search("river", in: folder.id).map(\.title), ["River Walk"])
        XCTAssertEqual(
            store.search("   ", in: nil).map(\.title),
            ["Shopping", "River Walk", "Morning", "Gear"]
        )
    }

    // MARK: - Trash

    @MainActor
    func testTrashIsExcludedFromListsAndCountsAndCanBeRestored() throws {
        let store = try makeStore()
        let keptID = store.createNote()
        let deletedID = store.createNote()
        store.updateTitle("Kept", for: keptID)
        store.updateTitle("Deleted", for: deletedID)

        store.deleteNote(deletedID)

        XCTAssertEqual(store.visibleNotes(in: nil).map(\.id), [keptID])
        XCTAssertEqual(store.noteCount(in: nil), 1)
        XCTAssertEqual(store.trashedNotes.map(\.id), [deletedID])
        XCTAssertTrue(store.search("deleted", in: nil).isEmpty)
        XCTAssertEqual(store.trashedNotes(matching: "deleted").map(\.id), [deletedID])

        store.restoreNote(deletedID)

        XCTAssertEqual(Set(store.visibleNotes(in: nil).map(\.id)), [keptID, deletedID])
        XCTAssertEqual(store.noteCount(in: nil), 2)
        XCTAssertTrue(store.trashedNotes.isEmpty)
    }

    @MainActor
    func testTrashedNotesAreOrderedByDeletionDate() throws {
        let older = Note(title: "Older", deletedAt: date(10))
        let newer = Note(title: "Newer", deletedAt: date(20))
        let active = Note(title: "Active", updatedAt: date(30))
        let store = try makeStore(notes: [older, active, newer])

        XCTAssertEqual(store.trashedNotes.map(\.title), ["Newer", "Older"])
    }

    // MARK: - Row previews

    @MainActor
    func testSnippetUsesFirstBodyLineThenChecklistSummary() throws {
        let store = try makeStore()

        let bodyID = store.createNote()
        store.updateBody("\n  First line  \nSecond line", for: bodyID)
        XCTAssertEqual(store.snippet(for: try XCTUnwrap(store.note(id: bodyID))), "First line")

        let checklistID = store.createNote()
        store.addChecklistItem(to: checklistID)
        store.addChecklistItem(to: checklistID)
        let items = try XCTUnwrap(store.note(id: checklistID)?.checklist)
        store.setChecklistItem(items[0].id, checked: true, for: checklistID)
        XCTAssertEqual(
            store.snippet(for: try XCTUnwrap(store.note(id: checklistID))),
            "1 of 2 completed"
        )

        let emptyID = store.createNote()
        XCTAssertEqual(store.snippet(for: try XCTUnwrap(store.note(id: emptyID))), "")
    }

    // MARK: - Subfolders

    @MainActor
    func testSubfoldersCreateMoveDeleteAndPaths() throws {
        let store = try makeStore()

        let workID = try XCTUnwrap(store.createFolder(named: "Work"))
        let ideasID = try XCTUnwrap(store.createFolder(named: "Ideas", in: workID))
        let deepID = try XCTUnwrap(store.createFolder(named: "Deep", in: ideasID))

        XCTAssertEqual(store.childFolders(of: nil).map(\.name), ["Work"])
        XCTAssertEqual(store.childFolders(of: workID).map(\.name), ["Ideas"])
        XCTAssertEqual(store.folderPath(deepID), "Work/Ideas/Deep")
        XCTAssertNil(store.createFolder(named: "ideas", in: workID))

        // The parent links survive a save and reload.
        let reloaded = NotebookStore(directoryURL: directory)
        XCTAssertEqual(reloaded.folderPath(deepID), "Work/Ideas/Deep")

        // A folder can never move into itself or its own descendant.
        store.moveFolder(workID, to: deepID)
        XCTAssertEqual(store.folderPath(workID), "Work")
        XCTAssertEqual(store.folderPath(deepID), "Work/Ideas/Deep")
        store.moveFolder(workID, to: workID)
        XCTAssertEqual(store.folderPath(workID), "Work")

        store.moveFolder(ideasID, to: nil)
        XCTAssertEqual(store.folderPath(ideasID), "Ideas")
        XCTAssertEqual(store.folderPath(deepID), "Ideas/Deep")
        XCTAssertTrue(store.childFolders(of: workID).isEmpty)
        XCTAssertEqual(store.childFolders(of: nil).map(\.name), ["Ideas", "Work"])

        store.deleteFolder(ideasID)
        XCTAssertFalse(store.folders.contains { $0.id == ideasID })
        XCTAssertFalse(store.folders.contains { $0.id == deepID })
        XCTAssertTrue(store.folders.contains { $0.id == workID })
    }

    @MainActor
    func testDeletingSubfolderMovesNotesToParentAndCountsIncludeDescendants() throws {
        let store = try makeStore()
        let parentID = try XCTUnwrap(store.createFolder(named: "Parent"))
        let childID = try XCTUnwrap(store.createFolder(named: "Child", in: parentID))
        let grandchildID = try XCTUnwrap(store.createFolder(named: "Grandchild", in: childID))

        let parentNote = store.createNote(in: parentID)
        let childNote = store.createNote(in: childID)
        let grandchildNote = store.createNote(in: grandchildID)
        let unfiledNote = store.createNote()

        XCTAssertEqual(store.noteCount(in: parentID), 1)
        XCTAssertEqual(store.noteCount(in: parentID, includingSubfolders: true), 3)
        XCTAssertEqual(store.noteCount(in: childID, includingSubfolders: true), 2)
        XCTAssertEqual(store.noteCount(in: nil, includingSubfolders: true), 4)
        XCTAssertEqual(
            store.folderName(for: try XCTUnwrap(store.note(id: grandchildNote))),
            "Parent/Child/Grandchild"
        )

        // Deleting a subtree moves its notes to the deleted folder's parent.
        store.deleteFolder(childID)

        XCTAssertEqual(store.note(id: childNote)?.folderID, parentID)
        XCTAssertEqual(store.note(id: grandchildNote)?.folderID, parentID)
        XCTAssertEqual(store.note(id: parentNote)?.folderID, parentID)
        XCTAssertNil(store.note(id: unfiledNote)?.folderID)
        XCTAssertEqual(store.noteCount(in: parentID, includingSubfolders: true), 3)
        XCTAssertEqual(store.noteCount(in: nil), 4)

        // Deleting a top-level folder returns everything to All Notes.
        store.deleteFolder(parentID)

        XCTAssertNil(store.note(id: parentNote)?.folderID)
        XCTAssertNil(store.note(id: childNote)?.folderID)
        XCTAssertNil(store.note(id: grandchildNote)?.folderID)
        XCTAssertEqual(store.notes.count, 4)
    }

    // MARK: - Sort orders

    @MainActor
    func testSortOrdersKeepPinnedNotesFirst() throws {
        let pinned = Note(title: "Zebra", createdAt: date(5), updatedAt: date(5), isPinned: true)
        let older = Note(title: "Beta", createdAt: date(30), updatedAt: date(10))
        let newer = Note(title: "Alpha", createdAt: date(20), updatedAt: date(40))
        let store = try makeStore(notes: [older, pinned, newer])

        XCTAssertEqual(
            store.visibleNotes(in: nil).map(\.title),
            ["Zebra", "Alpha", "Beta"]
        )
        XCTAssertEqual(
            store.visibleNotes(in: nil, sortedBy: .dateCreated).map(\.title),
            ["Zebra", "Beta", "Alpha"]
        )
        XCTAssertEqual(
            store.visibleNotes(in: nil, sortedBy: .titleAscending).map(\.title),
            ["Zebra", "Alpha", "Beta"]
        )
        XCTAssertEqual(
            store.visibleNotes(in: nil, sortedBy: .titleDescending).map(\.title),
            ["Zebra", "Beta", "Alpha"]
        )
        XCTAssertEqual(
            store.search("a", in: nil, sortedBy: .titleAscending).map(\.title),
            ["Zebra", "Alpha", "Beta"]
        )
    }

    // MARK: - Legacy decoding

    @MainActor
    func testLegacyFoldersWithoutParentIDLoadAtTopLevel() throws {
        let folderID = UUID()
        let fixture = LegacyFoldersNotebookFixture(
            notes: [Note(title: "Old", updatedAt: date(1), folderID: folderID)],
            folders: [LegacyFolderFixture(id: folderID, name: "Legacy")]
        )
        try JSONEncoder().encode(fixture)
            .write(to: directory.appendingPathComponent("notes.json"))

        let store = NotebookStore(directoryURL: directory)

        XCTAssertNil(store.persistenceError)
        let folder = try XCTUnwrap(store.folders.first)
        XCTAssertEqual(folder.id, folderID)
        XCTAssertEqual(folder.name, "Legacy")
        XCTAssertNil(folder.parentID)
        XCTAssertEqual(store.folderPath(folderID), "Legacy")
        XCTAssertEqual(store.childFolders(of: nil).map(\.id), [folderID])
        XCTAssertEqual(store.folderName(for: try XCTUnwrap(store.notes.first)), "Legacy")
    }

    @MainActor
    func testLegacyNotesWithoutCreatedAtFallBackToUpdatedAt() throws {
        struct LegacyNote: Codable {
            let id: UUID
            let title: String
            let updatedAt: Date
        }

        let olderID = UUID()
        let newerID = UUID()
        let legacyNotes = [
            LegacyNote(id: olderID, title: "Older", updatedAt: date(10)),
            LegacyNote(id: newerID, title: "Newer", updatedAt: date(20))
        ]
        try JSONEncoder().encode(legacyNotes)
            .write(to: directory.appendingPathComponent("notes.json"))

        let store = NotebookStore(directoryURL: directory)

        XCTAssertEqual(store.note(id: olderID)?.createdAt, date(10))
        XCTAssertEqual(store.note(id: newerID)?.createdAt, date(20))
        XCTAssertEqual(
            store.visibleNotes(in: nil, sortedBy: .dateCreated).map(\.title),
            ["Newer", "Older"]
        )
    }
}
