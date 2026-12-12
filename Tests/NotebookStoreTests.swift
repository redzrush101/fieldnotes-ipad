import Foundation
import XCTest
@testable import Fieldnotes

final class NotebookStoreTests: XCTestCase {
    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldnotesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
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
    func testDeletePersistsAndUnknownIdentifiersAreIgnored() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let id = store.createNote()

        store.deleteNote(UUID())
        XCTAssertNotNil(store.note(id: id))
        store.deleteNote(id)

        XCTAssertTrue(NotebookStore(directoryURL: directory).notes.isEmpty)
    }

    @MainActor
    func testSaveFailureKeepsTheInMemoryEdit() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directoryURL: directory)
        let id = store.createNote()
        let file = directory.appendingPathComponent("notes.json")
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
        let file = directory.appendingPathComponent("notes.json")
        let invalidData = Data("incomplete backup".utf8)
        try invalidData.write(to: file)

        let store = NotebookStore(directoryURL: directory)
        store.createNote()

        XCTAssertNotNil(store.persistenceError)
        XCTAssertEqual(try Data(contentsOf: file), invalidData)
    }
}
