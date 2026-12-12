# macOS CI

The GitHub Actions workflow uses the shared `nix develop` environment on `macos-26`. It checks the shell and Python tooling, uses the Xcode iPhoneOS SDK to compile an ARM64 Mach-O test dylib, ad hoc signs it on the runner, and inspects it with the analysis script. The inspection checks for the expected architecture and exported test symbol. [GitHub runner images](https://github.com/actions/runner-images)

## Signing and IPA generation

The firmware copy of Notes has an ad hoc CodeDirectory backed by Apple’s restore trust cache, as verified in the [findings](findings.md). iPadOS evaluates application trust at install and launch and checks signed entitlements for protected capabilities. A GitHub runner can ad hoc sign the test dylib. Deploying a new build with Notes’ platform identity and privileges requires Apple authorization beyond the runner’s signing tools. Packaging the copied bundle as an IPA leaves those requirements in force. [Apple Platform Security](https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web) · [Apple entitlement validation](https://developer.apple.com/library/archive/technotes/tn2415/_index.html)

The workflow has no upload step. The pinned development shell, Mach-O inspection, and lint checks were exercised on NixOS. The GitHub-hosted Xcode test is configured and awaits a run in a GitHub repository.
