# Fieldnotes

Fieldnotes is a native iPad notes app built as an open-source reimplementation of Apple Notes. It has folders and subfolders, tags, pinning, search, a rich text editor with checklists, tables, lists and math results, attachments, document scanning, markup, audio recording and transcription, note locking, PDF/Markdown sharing, and PencilKit ink with handwriting recognition and Smart Script-style text-to-handwriting synthesis that can match your own writing style. Notes and drawings are saved on the iPad.

## Build and run

Open `Fieldnotes.xcodeproj` in Xcode and choose the **Fieldnotes** scheme. Select an iPad simulator, or select your development team under **Signing & Capabilities** to run on a connected iPad. The deployment target is iPadOS 17.

```bash
xcodebuild -project Fieldnotes.xcodeproj -scheme Fieldnotes \
  -destination 'generic/platform=iOS Simulator' build
```

[GitHub Actions](https://github.com/redzrush101/fieldnotes-ipad/actions) runs the simulator tests and makes a device IPA available as a build artifact. The default IPA is unsigned and needs signing before installation on a stock iPad. A signed build requires a matching Apple Distribution certificate and an Ad Hoc provisioning profile for `com.redzrush101.fieldnotes`, with the destination iPad registered in the profile. The workflow reads these from `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, and `APPLE_PROVISIONING_PROFILE_BASE64` in GitHub Actions secrets.

## Source layout

- `App/UI/` contains the SwiftUI shell, editor, and feature views (folders, trash, formatting, attachments, scanning, markup, locking, audio, tables, math, links, Smart Script).
- `App/Model/` contains the note model, on-device persistence, and list/search queries.
- `App/Handwriting/` contains the handwriting synthesis engine: glyph outline extraction, skeletonization, style estimation, PencilKit bridging, and the shared geometry types.
- `Tests/` contains model, query, formatting, handwriting, adapter, table, transcription, and lock tests.
- `scripts/add-sources.py` wires every source under `App/` and `Tests/` into the Xcode project; run it after adding files.

The [Apple Notes research](docs/research.md), [Smart Script findings](docs/findings.md), and [feature parity checklist](docs/feature-parity.md) are included for reference. Fieldnotes uses public iPadOS frameworks. The extracted firmware, Apple resources, and local analysis output live under the Git-ignored `resources/` directory.
