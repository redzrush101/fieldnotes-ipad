# Fieldnotes

Fieldnotes is a native iPad notes app. Create and search notes, edit their text, and sketch with Apple Pencil using PencilKit. The app saves notes and drawings on the iPad.

## Build and run

Open `Fieldnotes.xcodeproj` in Xcode and choose the **Fieldnotes** scheme. Select an iPad simulator, or select your development team under **Signing & Capabilities** to run on a connected iPad. The deployment target is iPadOS 17.

```bash
xcodebuild -project Fieldnotes.xcodeproj -scheme Fieldnotes \
  -destination 'generic/platform=iOS Simulator' build
```

[GitHub Actions](https://github.com/redzrush101/fieldnotes-ipad/actions) runs the simulator tests and makes a device IPA available as a build artifact. The default IPA is unsigned and needs signing before installation on a stock iPad. A signed build requires a matching Apple Distribution certificate and an Ad Hoc provisioning profile for `com.redzrush101.fieldnotes`, with the destination iPad registered in the profile. The workflow reads these from `APPLE_CERTIFICATE_P12_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, and `APPLE_PROVISIONING_PROFILE_BASE64` in GitHub Actions secrets.

## Source layout

- `App/UI/` contains the SwiftUI note list and editor plus the PencilKit canvas bridge.
- `App/Model/` contains the note model and on-device persistence.
- `Tests/` contains persistence tests.

The [Apple Notes research](docs/research.md) and [Smart Script findings](docs/findings.md) are included for reference. Fieldnotes uses public iPadOS frameworks. The extracted firmware, Apple resources, and local analysis output live under the Git-ignored `resources/` directory.
