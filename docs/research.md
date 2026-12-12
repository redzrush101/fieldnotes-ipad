# Apple Notes on iPadOS

Offline research on Apple’s Notes app and Smart Script on iPadOS 27.2.1, build 24B156, for the Wi-Fi 11-inch iPad Pro (4th generation, M2, `iPad14,3`). Apple lists 27.2.1 as the current public release. The restore archive also covers `iPad14,4`, `iPad14,5`, and `iPad14,6`. [Apple releases](https://support.apple.com/en-us/100100) · [Firmware metadata](https://api.ipsw.me/v4/device/iPad14,3)

## Reproduce the extraction

Run the scripts from the checkout using the pinned tool environment. On NixOS the filesystem stage uses a read-only APFS FUSE mount. The restore download is 11,723,832,868 bytes, and the mounted-image, cache, and analysis stages need additional local storage.

```bash
nix develop
scripts/download-firmware.sh
scripts/extract-firmware.sh --build-key 24B156 --device iPad14,3 \
  resources/firmware/iPad14,3_27.2.1_24B156_Restore.ipsw
```

The downloader verifies SHA-256 against the pinned firmware metadata. Extraction writes firmware files, trust caches, dyld cache subfiles, and standalone analysis copies of selected frameworks beneath `resources/builds/24B156/`. Keep each dyld cache’s main file, numbered subcaches, and symbols subcache together. The repository ignores `resources/`, which also holds local reports and decompiler output.

## Inspect a cache image or Mach-O

Use the full image path printed by `ipsw dyld info --dylibs`. Use `--binary` for standalone Mach-O files, including Notes and `handwritingd`. Both input options can be repeated.

```bash
build=resources/builds/24B156
cache=$(find "$build/cache" -maxdepth 2 -name dyld_shared_cache_arm64e -print -quit)
notes=$(find "$build/rootfs" -path '*/staged_system_apps/MobileNotes.app/MobileNotes' -print -quit)
scripts/analyze-notes.sh --binary "$notes" --cache-image "$cache" \
  /System/Library/PrivateFrameworks/CoreHandwriting.framework/CoreHandwriting
```

The static report includes load commands, disassembly, symbol and metadata listings, and embedded entitlements where the input contains them. Add `--xpc` to run the longer `ipsw nsxpc` scan for each selected cache image. Tool exit status is captured with each command.

For focused pseudocode, supply an extracted Mach-O and unslid function addresses to Rizin with the Ghidra decompiler. These examples analyze the Notes entry point and the PencilKit AutoRefine task coordinator from 24B156.

```bash
nix develop .#decompile --command scripts/decompile-notes.sh "$notes" 0x100004390
nix develop .#decompile --command scripts/decompile-notes.sh "$build/libraries/PencilKit" 0x1cafd2c48
```

See [the findings](findings.md) for the investigated Smart Script path and [macOS CI](ci.md) for the validation and signing limits.
