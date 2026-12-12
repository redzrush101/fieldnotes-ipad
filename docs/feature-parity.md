# Apple Notes feature parity

Target: the complete user-visible feature set of Apple Notes on iPadOS,
reimplemented with public Apple APIs. Status legend: **done** (implemented and
covered by the current build/tests), **wip** (implemented in this branch,
pending macOS CI), **planned** (not implemented yet).

## Organization

| Feature | Status | Where |
| --- | --- | --- |
| Folders, create/rename/delete | done | `NotebookStore`, `FolderSidebarView` |
| Nested folders | wip | `NoteFolder.parentID` |
| Pin notes | done | `Note.isPinned`, `NotebookQueries` |
| Sort (edited/created/title) | wip | `NotebookQueries` sort orders |
| List and gallery views | wip | `NotebookView` gallery grid |
| Recently Deleted, restore, purge | done | `TrashView`, `NotebookStore` |
| Tags and tag browser | done | `TagsEditorView`, `Note.tags` |
| Move notes between folders | done | `NotebookStore.moveNote` |

## Editing

| Feature | Status | Where |
| --- | --- | --- |
| Rich text styles (title/heading/subheading/body/monospaced) | done | `FormattingToolbar` |
| Bold/italic/underline/strikethrough | done | `FormattingToolbar` |
| Checklists | done | `ChecklistEditorView` |
| Tables | wip | `TableEditorView` |
| Bulleted/numbered lists | wip | `ListFormatting` |
| Links with preview cards | wip | `LinkPreviewView` |
| Math notes | wip | `MathNotesView` |
| Attachments (photos/files) | done | `AttachmentGridView` |
| Document scanning | wip | `DocumentScannerView` |
| Markup on images/PDFs | wip | `MarkupView` |
| Audio recording and transcription | wip | `AudioRecorderView`, `TranscriptionController` |
| Ink canvas (PencilKit) | done | `InkCanvas` |
| Handwriting recognition (ink to text) | done | `InkCanvas` + Vision |
| Smart Script (text to handwriting) | done | `HandwritingSynthesizer`, `SmartScriptSheet` |
| Personalized style matching | done | `HandwritingStyleEstimator` |
| Handwriting reflow / auto-refine | planned | - |
| Undo/redo, find in note | planned | - |

## Security and sharing

| Feature | Status | Where |
| --- | --- | --- |
| Lock notes (passcode/Face ID) | wip | `NoteLockController`, `LockNoteView` |
| Export/share PDF and Markdown | done | `NoteShareSheet` |
| Print | planned | - |
| iCloud collaboration | planned | Requires CloudKit entitlements |

## System integration

| Feature | Status | Where |
| --- | --- | --- |
| Quick Note / widgets / Shortcuts | planned | App Intents, WidgetKit |
| Handoff | planned | NSUserActivity |
| Drag and drop | planned | - |
| Keyboard shortcuts | planned | - |

## Known limits

- Apple's private Smart Script/CoreHandwriting engine cannot be called from an
  independently signed app; handwriting synthesis here is a native
  reimplementation. See `docs/findings.md`.
- iCloud collaboration and sync need an iCloud container entitlement that a
  personal signing setup does not provide.
- The app is built for iPad only (`TARGETED_DEVICE_FAMILY = 2`).
