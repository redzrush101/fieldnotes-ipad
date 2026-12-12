import Foundation
import PencilKit
import SwiftUI
import UIKit

@main
@MainActor
struct FieldnotesApp: App {
    @State private var notebook: NotebookStore
    private let demoScene: DemoScene?

    init() {
        if let scene = DemoScene.make(arguments: ProcessInfo.processInfo.arguments) {
            demoScene = scene
            _notebook = State(initialValue: scene.store)
        } else {
            demoScene = nil
            _notebook = State(initialValue: NotebookStore())
        }
    }

    var body: some Scene {
        WindowGroup {
            if let demoScene {
                NotebookView(
                    initialSelection: demoScene.initialSelection,
                    initialNoteID: demoScene.initialNoteID,
                    initialLayout: demoScene.initialLayout
                )
                .environment(notebook)
            } else {
                NotebookView()
                    .environment(notebook)
            }
        }
    }
}

// MARK: - Demo scenes

/// The screenshot states understood by `scripts/capture-ui.sh`. A demo launch
/// always uses a throwaway directory so previewing never reads or writes the
/// real Application Support store.
private enum DemoState: String, CaseIterable {
    case shell
    case list
    case editor
    case gallery
    case trash
    case locked

    static func parse(arguments: [String]) -> DemoState? {
        for (index, argument) in arguments.enumerated() {
            if argument == "-demoState" {
                let value = index + 1 < arguments.count
                    ? arguments[index + 1].lowercased()
                    : ""
                // A malformed flag still starts a demo, so a typo can never
                // fall back to the person's real store.
                return DemoState(rawValue: value) ?? .shell
            }
            let prefix = "-demoState="
            if argument.hasPrefix(prefix) {
                let value = String(argument.dropFirst(prefix.count)).lowercased()
                return DemoState(rawValue: value) ?? .shell
            }
        }
        return nil
    }
}

@MainActor
private struct DemoScene {
    let store: NotebookStore
    let initialSelection: FolderSelection
    let initialNoteID: UUID?
    let initialLayout: NotesLayout

    static func make(arguments: [String]) -> DemoScene? {
        guard let state = DemoState.parse(arguments: arguments) else { return nil }

        let identifiers = DemoIdentifiers()
        let seed = DemoSeed(identifiers: identifiers)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FieldnotesDemo-\(UUID().uuidString)", isDirectory: true)
        writeSeed(seed, to: directory)

        let store = NotebookStore(directoryURL: directory)
        if state == .locked {
            NoteLockController().lock(seed.journalNoteID, passcode: "2468")
        }

        let selection: FolderSelection
        let noteID: UUID?
        let layout: NotesLayout
        switch state {
        case .shell:
            selection = .allNotes
            noteID = seed.planningNoteID
            layout = .list
        case .list:
            selection = .folder(identifiers.work)
            noteID = seed.planningNoteID
            layout = .list
        case .editor:
            selection = .folder(identifiers.meetingNotes)
            noteID = seed.designNoteID
            layout = .list
        case .gallery:
            selection = .allNotes
            noteID = seed.planningNoteID
            layout = .gallery
        case .trash:
            selection = .trash
            noteID = seed.trashedNoteID
            layout = .list
        case .locked:
            selection = .folder(identifiers.personal)
            noteID = seed.journalNoteID
            layout = .list
        }

        return DemoScene(
            store: store,
            initialSelection: selection,
            initialNoteID: noteID,
            initialLayout: layout
        )
    }

    private static func writeSeed(_ seed: DemoSeed, to directory: URL) {
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let document = DemoNotebookDocument(notes: seed.notes, folders: seed.folders)
            let data = try JSONEncoder().encode(document)
            try data.write(
                to: directory.appendingPathComponent("notes.json"),
                options: .atomic
            )
        } catch {
            // Keep demo launches isolated even if the temporary file could not
            // be written; the store is still pointed at the temporary folder.
            NSLog("Fieldnotes demo setup failed: %@", error.localizedDescription)
        }
    }
}

private struct DemoNotebookDocument: Encodable {
    let notes: [Note]
    let folders: [NoteFolder]
}

private struct DemoIdentifiers {
    let work = UUID()
    let meetingNotes = UUID()
    let personal = UUID()
    let travel = UUID()

    let planningNote = UUID()
    let designNote = UUID()
    let groceryNote = UUID()
    let kyotoNote = UUID()
    let readingNote = UUID()
    let gardenNote = UUID()
    let offsiteNote = UUID()
    let recipeNote = UUID()
    let journalNote = UUID()
    let trashedNote = UUID()
}

private struct DemoSeed {
    let notes: [Note]
    let folders: [NoteFolder]

    let planningNoteID: UUID
    let designNoteID: UUID
    let journalNoteID: UUID
    let trashedNoteID: UUID

    init(identifiers: DemoIdentifiers) {
        let now = Date()

        func date(daysAgo: Double, hoursAgo: Double = 0) -> Date {
            now.addingTimeInterval(-(daysAgo * 86_400 + hoursAgo * 3_600))
        }

        planningNoteID = identifiers.planningNote
        designNoteID = identifiers.designNote
        journalNoteID = identifiers.journalNote
        trashedNoteID = identifiers.trashedNote

        folders = [
            NoteFolder(id: identifiers.work, name: "Work"),
            NoteFolder(
                id: identifiers.meetingNotes,
                name: "Meeting Notes",
                parentID: identifiers.work
            ),
            NoteFolder(id: identifiers.personal, name: "Personal"),
            NoteFolder(id: identifiers.travel, name: "Travel")
        ]

        notes = [
            Note(
                id: identifiers.planningNote,
                title: "Q4 Planning",
                body: """
                Priorities for the quarter:
                • Ship the new iPad editor
                • Review onboarding with design
                • Schedule customer interviews
                """,
                createdAt: date(daysAgo: 24),
                updatedAt: date(daysAgo: 0, hoursAgo: 2),
                folderID: identifiers.work,
                isPinned: true,
                tags: ["planning", "work"]
            ),
            Note(
                id: identifiers.designNote,
                title: "Design Review Notes",
                body: """
                The new inspector feels much calmer. Keep the toolbar to three actions and move everything else into the overflow menu.

                Open questions:
                • Should search live in the list header?
                • How do pinned notes behave in gallery?
                """,
                createdAt: date(daysAgo: 9),
                updatedAt: date(daysAgo: 1, hoursAgo: 1),
                folderID: identifiers.meetingNotes,
                tags: ["design", "work"]
            ),
            Note(
                id: identifiers.groceryNote,
                title: "Grocery List",
                body: "",
                createdAt: date(daysAgo: 16),
                updatedAt: date(daysAgo: 1, hoursAgo: 5),
                folderID: identifiers.personal,
                tags: ["home"],
                checklist: [
                    ChecklistItem(text: "Lemons", isChecked: true),
                    ChecklistItem(text: "Parmesan", isChecked: true),
                    ChecklistItem(text: "Fresh pasta", isChecked: false),
                    ChecklistItem(text: "Basil", isChecked: false),
                    ChecklistItem(text: "Olive oil", isChecked: false),
                    ChecklistItem(text: "Black pepper", isChecked: false)
                ]
            ),
            Note(
                id: identifiers.kyotoNote,
                title: "Weekend in Kyoto",
                body: """
                Book the ryokan near Philosopher’s Path.
                Walk the trail early, before the crowds, then find a quiet tea house for lunch.
                """,
                createdAt: date(daysAgo: 30),
                updatedAt: date(daysAgo: 2, hoursAgo: 3),
                folderID: identifiers.travel,
                tags: ["japan", "travel"]
            ),
            Note(
                id: identifiers.readingNote,
                title: "Reading List",
                body: "",
                createdAt: date(daysAgo: 40),
                updatedAt: date(daysAgo: 3, hoursAgo: 2),
                folderID: identifiers.personal,
                tags: ["books"],
                checklist: [
                    ChecklistItem(text: "The Creative Act", isChecked: true),
                    ChecklistItem(text: "Thinking in Systems", isChecked: false),
                    ChecklistItem(text: "A Pattern Language", isChecked: false)
                ]
            ),
            Note(
                id: identifiers.gardenNote,
                title: "Sketch: Garden Layout",
                body: """
                Planting plan for the spring.
                Leave room for the climbing roses and a small bench by the wall.
                """,
                createdAt: date(daysAgo: 6),
                updatedAt: date(daysAgo: 3, hoursAgo: 6),
                drawingData: DemoDrawing.make(),
                folderID: identifiers.personal,
                tags: ["garden"],
                checklist: [
                    ChecklistItem(text: "Order bulbs", isChecked: true),
                    ChecklistItem(text: "Measure the raised bed", isChecked: false),
                    ChecklistItem(text: "Turn the compost", isChecked: false)
                ]
            ),
            Note(
                id: identifiers.offsiteNote,
                title: "Team Offsite Ideas",
                body: """
                A cabin with good wifi, long tables and a trail nearby.
                Spend the morning on the roadmap, then leave the afternoon open.
                """,
                createdAt: date(daysAgo: 13),
                updatedAt: date(daysAgo: 4, hoursAgo: 1),
                folderID: identifiers.work,
                tags: ["ideas", "work"]
            ),
            Note(
                id: identifiers.recipeNote,
                title: "Recipe: Lemon Pasta",
                body: """
                Zest two lemons into warm cream, then fold in parmesan off the heat.
                Toss with fresh pasta and plenty of black pepper.
                """,
                createdAt: date(daysAgo: 21),
                updatedAt: date(daysAgo: 5, hoursAgo: 4),
                folderID: identifiers.personal,
                tags: ["food"]
            ),
            Note(
                id: identifiers.journalNote,
                title: "Private Journal",
                body: """
                A quiet place to think.
                Write a little every morning before the day gets loud.
                """,
                createdAt: date(daysAgo: 60),
                updatedAt: date(daysAgo: 8, hoursAgo: 2),
                folderID: identifiers.personal,
                tags: ["journal"]
            ),
            Note(
                id: identifiers.trashedNote,
                title: "Old Meeting Notes",
                body: """
                Catch up on the migration checklist and archive the old action items.
                """,
                createdAt: date(daysAgo: 45),
                updatedAt: date(daysAgo: 14),
                folderID: identifiers.work,
                tags: ["work"],
                deletedAt: date(daysAgo: 2)
            )
        ]
    }
}

// MARK: - Demo drawing

private enum DemoDrawing {
    static func make() -> Data? {
        let points: [PKStrokePoint] = (0...24).map { index in
            let progress = Double(index) / 24
            let x = CGFloat(40 + progress * 220)
            let y = CGFloat(110 + sin(progress * Double.pi * 2) * 38)
            return PKStrokePoint(
                location: CGPoint(x: x, y: y),
                timeOffset: progress,
                size: CGSize(width: 3, height: 3),
                opacity: 1,
                force: 1,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let stroke = PKStroke(
            ink: PKInk(
                .pen,
                color: UIColor(red: 0.42, green: 0.30, blue: 0.16, alpha: 1)
            ),
            path: path
        )
        return PKDrawing(strokes: [stroke]).dataRepresentation()
    }
}
