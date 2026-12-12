#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/extract-firmware.sh [options] <firmware.ipsw>

Extract Apple Notes research inputs with blacktop/ipsw. All outputs are written
under resources/builds/<build-key>/:
  images/  the original filesystem image
  rootfs/  selected app, framework, model and service files
  cache/   dyld shared cache main files and subcaches
  libraries/  standalone analysis copies of selected cached images
  trustcaches/  original trust-cache files

Options:
  --build-key KEY  Output directory name (default: inferred from IPSW filename)
  --device DEVICE  IPSW product type (default: inferred from IPSW filename)
  -h, --help       Show this help

Run inside nix develop. This script uses the local IPSW and the standard
Apple firmware archive metadata supported by ipsw.
EOF
}

die() {
  printf 'extract-firmware: %s\n' "$*" >&2
  exit 2
}

ipsw_path=
build_key=
device=
while (($#)); do
  case "$1" in
    --build-key)
      (($# >= 2)) || die '--build-key requires a value'
      build_key=$2
      shift 2
      ;;
    --device)
      (($# >= 2)) || die '--device requires a value'
      device=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      (($# == 1)) || die 'expected one firmware IPSW path'
      ipsw_path=$1
      shift
      ;;
    -* )
      die "unknown option: $1"
      ;;
    *)
      [[ -z "$ipsw_path" ]] || die 'expected only one firmware IPSW path'
      ipsw_path=$1
      shift
      ;;
  esac
done

[[ -n "$ipsw_path" ]] || { usage >&2; exit 2; }
[[ -f "$ipsw_path" ]] || die "firmware file not found: $ipsw_path"

ipsw_path=$(cd "$(dirname "$ipsw_path")" && pwd)/$(basename "$ipsw_path")
filename=$(basename "$ipsw_path")
if [[ -z "$build_key" ]]; then
  build_key=${filename%.ipsw}
  build_key=${build_key%_Restore}
fi
if [[ -z "$device" ]]; then
  device=${filename%%_*}
fi
[[ "$build_key" =~ ^[[:alnum:]._-]+$ ]] || die "invalid build key: $build_key"
[[ "$build_key" != . && "$build_key" != .. ]] || die "invalid build key: $build_key"
[[ "$device" =~ ^[[:alnum:].,-]+$ ]] || die "invalid device identifier: $device"

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
build_dir="$repo_root/resources/builds/$build_key"
command -v ipsw >/dev/null 2>&1 || die 'enter nix develop to make ipsw available'
mkdir -p "$build_dir"/{images,rootfs,cache,libraries,trustcaches,tmp}
export TMPDIR="$build_dir/tmp"

printf 'Extracting filesystem DMG into %s/images\n' "$build_dir"
ipsw extract --dmg fs --output "$build_dir/images" --device "$device" "$ipsw_path"
ipsw extract --pattern '[.]trustcache$' --output "$build_dir/trustcaches" "$ipsw_path"

printf 'Extracting Notes related filesystem paths into %s/rootfs\n' "$build_dir"
notes_pattern='(?i)(/(MobileNotes|Notes)\.app/|/System/Library/(PrivateFrameworks/(CoreHandwriting|Handwriting[^/]*|Notes[^/]*|PaperKit[^/]*|PencilKit[^/]*)\.framework/|Frameworks/(PencilKit|PaperKit)\.framework/|FeatureFlags/Domain/(CoreHandwriting|MobileNotes|Notes|PencilKit)\.plist$|Launch(Daemons|Agents)/[^/]*(notes|handwriting|scribble)[^/]*\.plist$)|/usr/(libexec|sbin)/[^/]*(notes|handwriting|scribble)[^/]*$|/com_apple_MobileAsset_UAF_Handwriting_[^/]+/|/[^/]*(MobileNotes|CoreHandwriting|handwritingd)[^/]*\.(ipa|sb)$)'
ipsw extract --files --pattern "$notes_pattern" --output "$build_dir/rootfs" --device "$device" "$ipsw_path"

printf 'Extracting dyld shared cache into %s/cache\n' "$build_dir"
ipsw extract --dyld --dyld-arch arm64e --output "$build_dir/cache" --device "$device" "$ipsw_path"

shopt -s nullglob
caches=("$build_dir"/cache/*/dyld_shared_cache_arm64e)
(( ${#caches[@]} == 1 )) || die 'expected one iPadOS arm64e dyld shared cache'
cache=${caches[0]}
cache_index="$build_dir/cache/images.txt"
ipsw dyld info --dylibs "$cache" >"$cache_index"
images=(
  /System/Library/PrivateFrameworks/CoreHandwriting.framework/CoreHandwriting
  /System/Library/PrivateFrameworks/NotesEditor.framework/NotesEditor
  /System/Library/PrivateFrameworks/NotesShared.framework/NotesShared
  /System/Library/PrivateFrameworks/NotesSupport.framework/NotesSupport
  /System/Library/PrivateFrameworks/NotesUI.framework/NotesUI
  /System/Library/PrivateFrameworks/NotesUIServices.framework/NotesUIServices
  /System/Library/Frameworks/PaperKit.framework/PaperKit
  /System/Library/Frameworks/PencilKit.framework/PencilKit
)
for image in "${images[@]}"; do
  if grep -Fq -- "$image" "$cache_index"; then
    ipsw dyld extract --force --slide --output "$build_dir/libraries" "$cache" "$image"
  else
    printf 'Cache image unavailable: %s\n' "$image" >&2
  fi
done

printf 'Firmware extraction completed: %s\n' "$build_dir"
