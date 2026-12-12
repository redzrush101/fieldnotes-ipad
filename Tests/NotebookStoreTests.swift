import Foundation
import XCTest
@testable import Fieldnotes

private struct LegacyNote: Codable {
    let id: UUID
    let title: String
    let body: String
    let updatedAt: Date
    let drawingData: Data?
}

final class NotebookStoreTests: XCTestCase {
    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldnotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func notesFile(in directory: URL) -> URL {
        directory.appendingPathComponent("notes.json")
    }

    @MainActor
    func testTextAndDrawingPersistAcrossStoreInstances() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let id = store.createNote()
        let drawing = Data([0, 1, 2, 255])

        store.updateTitle("A field note", for: id)
        store.updateBody("Observed near the river.", for: id)
        store.updateDrawing(drawing, for: id)

        let reloaded = NotebookStore(directoryURL: directory)
        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(reloaded.note(id: id)?.title, "A field note")
        XCTAssertEqual(reloaded.note(id: id)?.body, "Observed near the river.")
        XCTAssertEqual(reloaded.note(id: id)?.drawingData, drawing)
    }

    @MainActor
    func testLegacyBareArrayLoadsWithDefaultsAndKeepsContent() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID()
        let updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let drawing = Data([9, 8, 7])
        let legacyNotes = [
            LegacyNote(
                id: id,
                title: "Old note",
                body: "Existing body",
                updatedAt: updatedAt,
                drawingData: drawing
            )
        ]
        try JSONEncoder().encode(legacyNotes).write(to: notesFile(in: directory))

        let store = NotebookStore(directoryURL: directory)
        let note = try XCTUnwrap(store.note(id: id))
        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(note.title, "Old note")
        XCTAssertEqual(note.body, "Existing body")
        XCTAssertEqual(note.drawingData, drawing)
        XCTAssertEqual(note.updatedAt.timeIntervalSince1970, 1_700_000_000, accuracy: 0.001)
        XCTAssertNil(note.folderID)
        XCTAssertFalse(note.isPinned)
        XCTAssertEqual(note.tags, [])
        XCTAssertNil(note.deletedAt)
        XCTAssertEqual(note.checklist, [])
        XCTAssertEqual(note.attachments, [])
        XCTAssertNil(note.richTextData)
        XCTAssertTrue(store.folders.isEmpty)

        // Saving after a legacy load upgrades the file without changing the
        // note's identifier or its existing content.
        store.setPinned(true, for: id)
        let reloaded = NotebookStore(directoryURL: directory)
        let reloadedNote = try XCTUnwrap(reloaded.note(id: id))
        XCTAssertEqual(reloadedNote.id, id)
        XCTAssertEqual(reloadedNote.title, "Old note")
        XCTAssertEqual(reloadedNote.body, "Existing body")
        XCTAssertEqual(reloadedNote.drawingData, drawing)
        XCTAssertTrue(reloadedNote.isPinned)
    }

    @MainActor
    func testDeleteMovesToTrashAndSupportsRestoreAndPermanentDeletion() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let id = store.createNote()

        store.deleteNote(id)
        XCTAssertEqual(store.notes.count, 1)
        XCTAssertNotNil(store.note(id: id)?.deletedAt)
        XCTAssertNotNil(NotebookStore(directoryURL: directory).note(id: id)?.deletedAt)

        store.restoreNote(id)
        XCTAssertNil(store.note(id: id)?.deletedAt)
        XCTAssertNil(NotebookStore(directoryURL: directory).note(id: id)?.deletedAt)

        store.deleteNote(id)
        store.permanentlyDeleteNote(id)
        XCTAssertNil(store.note(id: id))
        XCTAssertTrue(NotebookStore(directoryURL: directory).notes.isEmpty)
    }

    @MainActor
    func testUnknownNoteIdentifiersAreIgnored() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let id = store.createNote()
        let unknownID = UUID()

        store.deleteNote(unknownID)
        store.restoreNote(unknownID)
        store.permanentlyDeleteNote(unknownID)
        store.setPinned(true, for: unknownID)
        store.setTags(["unknown"], for: unknownID)
        store.moveNote(unknownID, to: nil)
        store.addChecklistItem(to: unknownID)
        store.deleteNote(id)

        XCTAssertNotNil(store.note(id: id))
    }

    @MainActor
    func testFoldersPersistRenameAndMoveNotesToDefaultWhenDeleted() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)

        let folderID = try XCTUnwrap(store.createFolder(named: "  Field  "))
        XCTAssertEqual(store.folders.map(\.name), ["Field"])
        XCTAssertNil(store.createFolder(named: "   "))
        XCTAssertNil(store.createFolder(named: "field"))
        XCTAssertNil(store.createFolder(named: "FIELD"))

        store.renameFolder(folderID, to: "Fieldwork")
        XCTAssertEqual(store.folders.first?.name, "Fieldwork")
        store.renameFolder(folderID, to: "   ")
        XCTAssertEqual(store.folders.first?.name, "Fieldwork")

        let noteID = store.createNote(in: folderID)
        XCTAssertEqual(store.note(id: noteID)?.folderID, folderID)

        let reloaded = NotebookStore(directoryURL: directory)
        XCTAssertEqual(reloaded.folders.map(\.id), [folderID])
        XCTAssertEqual(reloaded.folders.first?.name, "Fieldwork")
        XCTAssertEqual(reloaded.note(id: noteID)?.folderID, folderID)

        let secondFolderID = try XCTUnwrap(reloaded.createFolder(named: "Archive"))
        reloaded.moveNote(noteID, to: secondFolderID)
        XCTAssertEqual(reloaded.note(id: noteID)?.folderID, secondFolderID)
        reloaded.moveNote(noteID, to: nil)
        XCTAssertNil(reloaded.note(id: noteID)?.folderID)

        reloaded.deleteFolder(folderID)
        XCTAssertFalse(reloaded.folders.contains(where: { $0.id == folderID }))
        XCTAssertTrue(reloaded.folders.contains(where: { $0.id == secondFolderID }))
        XCTAssertNil(reloaded.note(id: noteID)?.folderID)

        let afterDeletion = NotebookStore(directoryURL: directory)
        XCTAssertFalse(afterDeletion.folders.contains(where: { $0.id == folderID }))
        XCTAssertEqual(afterDeletion.notes.count, 1)
        XCTAssertNil(afterDeletion.note(id: noteID)?.folderID)
    }

    @MainActor
    func testDeletingAFolderMovesItsNotesToTheDefaultArea() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let folderID = try XCTUnwrap(store.createFolder(named: "Projects"))
        let firstNoteID = store.createNote(in: folderID)
        let secondNoteID = store.createNote(in: folderID)
        let unfiledNoteID = store.createNote()

        store.deleteFolder(folderID)

        XCTAssertNil(store.note(id: firstNoteID)?.folderID)
        XCTAssertNil(store.note(id: secondNoteID)?.folderID)
        XCTAssertNil(store.note(id: unfiledNoteID)?.folderID)
        XCTAssertEqual(store.notes.count, 3)
    }

    @MainActor
    func testPinsTagsAndRichTextPersist() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let id = store.createNote()
        let richText = Data([0x72, 0x74, 0x66, 0x01])

        store.setPinned(true, for: id)
        store.setTags(["river", "field"], for: id)
        store.updateRichText(richText, plainText: "Plain summary", for: id)

        let reloaded = NotebookStore(directoryURL: directory)
        let note = try XCTUnwrap(reloaded.note(id: id))
        XCTAssertTrue(note.isPinned)
        XCTAssertEqual(note.tags, ["river", "field"])
        XCTAssertEqual(note.richTextData, richText)
        XCTAssertEqual(note.body, "Plain summary")
    }

    @MainActor
    func testChecklistOperationsPersist() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let noteID = store.createNote()

        store.addChecklistItem(to: noteID)
        store.addChecklistItem(to: noteID)
        let initial = try XCTUnwrap(store.note(id: noteID)?.checklist)
        XCTAssertEqual(initial.count, 2)
        let firstID = initial[0].id
        let secondID = initial[1].id

        store.updateChecklistItem(firstID, text: "Collect water", for: noteID)
        store.setChecklistItem(firstID, checked: true, for: noteID)
        store.deleteChecklistItem(secondID, from: noteID)

        let reloaded = NotebookStore(directoryURL: directory)
        let checklist = try XCTUnwrap(reloaded.note(id: noteID)?.checklist)
        XCTAssertEqual(checklist.count, 1)
        XCTAssertEqual(checklist[0].id, firstID)
        XCTAssertEqual(checklist[0].text, "Collect water")
        XCTAssertTrue(checklist[0].isChecked)

        reloaded.updateChecklistItem(UUID(), text: "Ignored", for: noteID)
        reloaded.setChecklistItem(UUID(), checked: false, for: noteID)
        reloaded.deleteChecklistItem(UUID(), from: noteID)
        XCTAssertEqual(reloaded.note(id: noteID)?.checklist.count, 1)
    }

    @MainActor
    func testAttachmentsStoreBytesSeparatelyAndCanBeRemoved() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let noteID = store.createNote()
        let bytes = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01, 0x7F])

        store.addAttachment(
            data: bytes,
            filename: "field photo.png",
            typeIdentifier: "public.png",
            to: noteID
        )

        let note = try XCTUnwrap(store.note(id: noteID))
        let attachmentID = try XCTUnwrap(note.attachments.first?.id)
        XCTAssertEqual(note.attachments.count, 1)
        XCTAssertEqual(note.attachments[0].id, attachmentID)
        XCTAssertEqual(note.attachments[0].filename, "field photo.png")
        XCTAssertEqual(note.attachments[0].typeIdentifier, "public.png")

        let attachmentURL = try XCTUnwrap(store.attachmentURL(attachmentID, in: noteID))
        XCTAssertEqual(try Data(contentsOf: attachmentURL), bytes)
        let attachmentsRoot = directory.appendingPathComponent("attachments").path
        XCTAssertTrue(attachmentURL.path.hasPrefix(attachmentsRoot))

        let json = try String(contentsOf: notesFile(in: directory), encoding: .utf8)
        XCTAssertTrue(json.contains("field photo.png"))
        XCTAssertFalse(json.contains(bytes.base64EncodedString()))

        let reloaded = NotebookStore(directoryURL: directory)
        let reloadedURL = try XCTUnwrap(reloaded.attachmentURL(attachmentID, in: noteID))
        XCTAssertEqual(try Data(contentsOf: reloadedURL), bytes)

        reloaded.removeAttachment(attachmentID, from: noteID)
        XCTAssertNil(reloaded.attachmentURL(attachmentID, in: noteID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: attachmentURL.path))
        XCTAssertTrue(reloaded.note(id: noteID)?.attachments.isEmpty ?? false)
    }

    @MainActor
    func testPermanentDeletionCleansUpAttachmentBytes() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let noteID = store.createNote()
        store.addAttachment(
            data: Data("temporary attachment".utf8),
            filename: "temporary.txt",
            typeIdentifier: "public.plain-text",
            to: noteID
        )
        let attachmentID = try XCTUnwrap(store.note(id: noteID)?.attachments.first?.id)
        let attachmentURL = try XCTUnwrap(store.attachmentURL(attachmentID, in: noteID))

        store.deleteNote(noteID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachmentURL.path))

        store.permanentlyDeleteNote(noteID)
        XCTAssertNil(store.note(id: noteID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: attachmentURL.path))
        XCTAssertTrue(NotebookStore(directoryURL: directory).notes.isEmpty)
    }

    @MainActor
    func testAttachmentFilenamesCannotEscapeTheStorageDirectory() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let noteID = store.createNote()

        store.addAttachment(
            data: Data([1, 2, 3]),
            filename: "../../escape.txt",
            typeIdentifier: "public.data",
            to: noteID
        )

        let attachment = try XCTUnwrap(store.note(id: noteID)?.attachments.first)
        let attachmentID = attachment.id
        XCTAssertEqual(attachment.filename, "escape.txt")
        let attachmentURL = try XCTUnwrap(store.attachmentURL(attachmentID, in: noteID))
        let attachmentsRoot = directory.appendingPathComponent("attachments").standardizedFileURL.path
        XCTAssertTrue(attachmentURL.standardizedFileURL.path.hasPrefix(attachmentsRoot + "/"))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("escape.txt").path
        ))
    }

    @MainActor
    func testSaveFailureKeepsTheInMemoryEdit() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let id = store.createNote()
        let file = notesFile(in: directory)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)

        store.updateBody("Unsaved edit", for: id)

        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(store.note(id: id)?.body, "Unsaved edit")
    }

    @MainActor
    func testLoadFailureKeepsTheOriginalFile() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = notesFile(in: directory)
        let invalidData = Data("incomplete backup".utf8)
        try invalidData.write(to: file)

        let store = NotebookStore(directoryURL: directory)
        store.createNote()
        store.deleteNote(UUID())

        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try Data(contentsOf: file), invalidData)
    }
}
