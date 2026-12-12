import SwiftUI

@main
@MainActor
struct FieldnotesApp: App {
    @State private var notebook = NotebookStore()

    var body: some Scene {
        WindowGroup {
            NotebookView()
                .environment(notebook)
        }
    }
}
