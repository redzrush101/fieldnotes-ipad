# Apple Notes feature parity

Target: the complete user-visible feature set of Apple Notes on iPadOS,
reimplemented with public Apple APIs. Status legend: **done** (implemented and
covered by the current build/tests), **wip** (implemented in this branch,
pending macOS CI), **planned** (not implemented yet).

## Organization

| Feature | Status | Where |
| --- | --- | --- |
| Folders, create/rename/delete | done | `NotebookStore`, `FolderSidebarView` |
| Nested folders | done | `NoteFolder.parentID` |
| Pin notes | done | `Note.isPinned`, `NotebookQueries` |
| Sort (edited/created/title) | done | `NotebookQueries` sort orders |
| List and gallery views | done | `NotebookView` gallery grid |
| Recently Deleted, restore, purge | done | `TrashView`, `NotebookView` trash detail |
| Tags and tag browser | done (browser is display-only) | `TagsEditorView`, `FolderSidebarView` |
| Move notes between folders | done | `NotebookStore.moveNote` |

## Editing

| Feature | Status | Where |
| --- | --- | --- |
| Rich text styles (title/heading/subheading/body/monospaced) | done | `FormattingToolbar` |
| Bold/italic/underline/strikethrough | done | `FormattingToolbar` |
| Checklists | done | `ChecklistEditorView` |
| Tables | wip (component built, not yet in the toolbar) | `TableEditorView` |
| Bulleted/numbered lists | wip (component built) | `ListFormatting` |
| Links with preview cards | wip (component built) | `LinkPreviewView` |
| Math notes | wip (component built) | `MathNotesView` |
| Attachments (photos/files) | done | `AttachmentGridView` |
| Document scanning | done | `DocumentScannerView` |
| Markup on images/PDFs | done | `MarkupView` |
| Audio recording and transcription | done (recorder wired into the toolbar) | `AudioRecorderView`, `TranscriptionController` |
| Ink canvas (PencilKit) | done | `InkCanvas` |
| Handwriting recognition (ink to text) | done | `InkCanvas` + Vision |
| Smart Script (text to handwriting) | done | `HandwritingSynthesizer`, `SmartScriptSheet` |
| Personalized style matching | done | `HandwritingStyleEstimator` |
| Handwriting reflow / auto-refine | planned | - |
| Undo/redo, find in note | planned | - |

## Security and sharing

| Feature | Status | Where |
| --- | --- | --- |
| Lock notes (passcode/Face ID) | done | `NoteLockController`, `LockNoteView` |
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

## Verification

- `scripts/add-sources.py --check` keeps the Xcode project in sync.
- `.github/workflows/ipad-build.yml` builds the device app, packs the IPA,
  runs the XCTest suite in a simulator, and (for UI changes) captures
  simulator screenshots through `scripts/capture-ui.sh` as an artifact.
- Visual review is done on those screenshots; OCR and measured pixel
  inspection are used to verify specific layout claims.

## Known limits

- Apple's private Smart Script/CoreHandwriting engine cannot be called from an
  independently signed app; handwriting synthesis here is a native
  reimplementation. See `docs/findings.md`.
- iCloud collaboration and sync need an iCloud container entitlement that a
  personal signing setup does not provide.
- The app is built for iPad only (`TARGETED_DEVICE_FAMILY = 2`).
