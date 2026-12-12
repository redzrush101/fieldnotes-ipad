#!/usr/bin/env bash
# Offline, read-only inspection of unpacked Apple Notes Mach-O files and dyld caches.
# Reports are derived data and are written only beneath resources/.
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: scripts/analyze-notes.sh [--binary PATH]... [--cache PATH]...
       [--cache-image CACHE_PATH IMAGE_PATH]... [--xpc] [--output-dir PATH]

Inspect unpacked Mach-O files and/or dyld shared caches without modifying the
inputs. Repeat --binary for Notes.app and extracted libraries. Use
--cache-image CACHE_PATH IMAGE_PATH to inspect an image inside a shared cache
with ipsw, without extracting it. Reports are written beneath resources/ in a
timestamped directory by default. PATHs may contain spaces.

Use --xpc to run the longer ipsw NSXPC scan of each selected cache image.

Available host tools are used opportunistically: file, otool, nm, strings,
codesign, swift-demangle, llvm-objdump/llvm-nm/llvm-strings, ipsw, and
dyld_shared_cache_util. Missing tools are recorded in the report. The script
does not unpack caches or copy input binaries.
EOF
}

die() { printf 'analyze-notes: %s\n' "$*" >&2; exit 2; }
bins=()
caches=()
cache_images=()
scan_xpc=false
output_dir=""
while (($#)); do
  case "$1" in
    --binary|-b) (($# >= 2)) || die "--binary needs a path"; bins+=("$2"); shift 2 ;;
    --cache|-c) (($# >= 2)) || die "--cache needs a path"; caches+=("$2"); shift 2 ;;
    --cache-image) (($# >= 3)) || die "--cache-image needs CACHE_PATH and IMAGE_PATH"; cache_images+=("$2" "$3"); shift 3 ;;
    --xpc) scan_xpc=true; shift ;;
    --output-dir|-o) (($# >= 2)) || die "--output-dir needs a path"; output_dir="$2"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) die "unknown argument: $1 (use --help)" ;;
  esac
done
(( ${#bins[@]} + ${#caches[@]} + ${#cache_images[@]} > 0 )) || { usage >&2; exit 2; }

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || die "cannot locate scripts directory"
repo_root="$(cd -- "$script_dir/.." && pwd)" || die "cannot locate workspace root"
# Resolve explicit input paths before switching to the workspace root, so a
# relative path means relative to the caller's original directory.
for i in "${!bins[@]}"; do bins[i]="$(realpath -e -- "${bins[$i]}")" || die "binary path does not exist: ${bins[$i]}"; done
for i in "${!caches[@]}"; do caches[i]="$(realpath -e -- "${caches[$i]}")" || die "cache path does not exist: ${caches[$i]}"; done
for ((i=0; i<${#cache_images[@]}; i+=2)); do
  cache_images[i]="$(realpath -e -- "${cache_images[$i]}")" || die "cache path does not exist: ${cache_images[$i]}"
  [[ -f "${cache_images[$i]}" && -r "${cache_images[$i]}" ]] || die "cache is not a readable file: ${cache_images[$i]}"
done
cd -- "$repo_root" || die "cannot enter workspace root"
command -v python3 >/dev/null 2>&1 || die "python3 is required"

if [[ -z "$output_dir" ]]; then
  output_dir="resources/notes-analysis/$(date -u +%Y%m%dT%H%M%SZ)-$$"
fi
case "$output_dir" in
  resources|resources/*) ;;
  *) die "output directory must be beneath resources/" ;;
esac
output_dir=$(realpath -m -- "$output_dir") || die 'cannot resolve output directory'
[[ "$output_dir" == "$repo_root/resources/"* ]] || die 'output directory must be beneath resources/'

# Refuse to place derived reports in a trackable location. Git may not exist in
# an exported source tree; in that case, the caller must provide an ignored
# resources/ directory by repository configuration.
mkdir -p -- "$output_dir" || die "cannot create output directory: $output_dir"
if git rev-parse --show-toplevel >/dev/null 2>&1; then
  git check-ignore -q -- "$output_dir" || die "output path is not ignored by git: $output_dir"
fi

run_capture() {
  local dest="$1"; shift
  {
    printf 'COMMAND:'
    printf ' %q' "$@"
    printf '\n'
    "$@"
  } >"$dest" 2>&1
  local status=$?
  printf '\nEXIT_STATUS: %s\n' "$status" >>"$dest"
  return 0
}

safe_name() {
  local name
  name="$(basename -- "$1")"
  name="${name//[^a-zA-Z0-9._-]/_}"
  printf '%s' "${name:-input}"
}

for path in "${bins[@]}"; do
  [[ -f "$path" && -r "$path" ]] || die "binary is not a readable file: $path"
done
for path in "${caches[@]}"; do
  [[ -f "$path" && -r "$path" ]] || die "cache is not a readable file: $path"
done

manifest="$output_dir/manifest.txt"
{
  printf 'Generated UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'Workspace: %s\n' "$repo_root"
  printf 'Inputs are referenced by path and are not copied.\n'
} >"$manifest"

inspect_one() {
  local kind="$1" path="$2" name="$3" dest="$4"
  mkdir -p -- "$dest"
  {
    printf 'Kind: %s\nPath: %s\n' "$kind" "$path"
    if command -v file >/dev/null 2>&1; then file -- "$path"; else printf 'TOOL_UNAVAILABLE: file\n'; fi
  } >"$dest/overview.txt" 2>&1

  if [[ "$kind" == macho ]]; then
    python3 "$script_dir/analyze-notes-macho.py" "$path" >"$dest/macho-structure.txt" 2>&1 || true
    if command -v otool >/dev/null 2>&1; then
      run_capture "$dest/load-commands.txt" otool -l "$path"
      run_capture "$dest/linked-libraries.txt" otool -L "$path"
      run_capture "$dest/objc-metadata.txt" otool -ov "$path"
      run_capture "$dest/disassembly.txt" otool -tvV "$path"
    elif command -v llvm-objdump >/dev/null 2>&1; then
      run_capture "$dest/load-commands.txt" llvm-objdump --macho --private-headers "$path"
      run_capture "$dest/linked-libraries.txt" llvm-objdump --macho --dylibs-used "$path"
      run_capture "$dest/objc-metadata.txt" llvm-objdump --macho --objc-meta-data "$path"
      run_capture "$dest/disassembly.txt" llvm-objdump --macho --disassemble "$path"
    else
      for report in load-commands linked-libraries objc-metadata disassembly; do
        printf 'TOOL_UNAVAILABLE: otool\n' >"$dest/$report.txt"
      done
    fi
    if command -v llvm-nm >/dev/null 2>&1; then
      run_capture "$dest/symbols.txt" llvm-nm -a "$path"
    elif command -v nm >/dev/null 2>&1; then
      run_capture "$dest/symbols.txt" nm -a "$path"
    else
      printf 'TOOL_UNAVAILABLE: nm or llvm-nm\n' >"$dest/symbols.txt"
    fi
    if command -v codesign >/dev/null 2>&1; then
      run_capture "$dest/signature.txt" codesign -dv --verbose=4 "$path"
      run_capture "$dest/entitlements.plist" codesign -d --entitlements :- "$path"
    else
      printf 'TOOL_UNAVAILABLE: codesign\n' >"$dest/signature.txt"
      printf 'TOOL_UNAVAILABLE: codesign\n' >"$dest/entitlements.plist"
    fi
    if command -v ipsw >/dev/null 2>&1; then
      run_capture "$dest/ipsw-entitlements.txt" ipsw macho info --ent --ent-der "$path"
      run_capture "$dest/ipsw-metadata.txt" ipsw macho info --objc --objc-refs --swift --swift-all --demangle "$path"
    fi
    local symbol_tool=""
    if command -v llvm-nm >/dev/null 2>&1; then symbol_tool='llvm-nm'; elif command -v nm >/dev/null 2>&1; then symbol_tool='nm'; fi
    if command -v swift-demangle >/dev/null 2>&1 && [[ -n "$symbol_tool" ]]; then
      "$symbol_tool" -a "$path" 2>/dev/null | swift-demangle >"$dest/swift-demangled-symbols.txt" 2>&1 || true
    else
      printf 'TOOL_UNAVAILABLE: nm or swift-demangle\n' >"$dest/swift-demangled-symbols.txt"
    fi
  else
    printf 'Shared-cache input is inspected in place; it was not unpacked or copied.\n' >"$dest/macho-structure.txt"
    if command -v dyld_shared_cache_util >/dev/null 2>&1; then
      run_capture "$dest/cache-list.txt" dyld_shared_cache_util -list "$path"
    elif command -v ipsw >/dev/null 2>&1; then
      run_capture "$dest/cache-list.txt" ipsw dyld info --dylibs "$path"
    else
      printf 'TOOL_UNAVAILABLE: dyld_shared_cache_util\n' >"$dest/cache-list.txt"
    fi
    printf 'TOOL_NOT_RUN: pass extracted individual Mach-O paths with --binary for detailed analysis.\n' >"$dest/cache-details.txt"
  fi

  local strings_tool=""
  if [[ "$kind" == macho ]]; then
    if command -v strings >/dev/null 2>&1; then strings_tool='strings'; elif command -v llvm-strings >/dev/null 2>&1; then strings_tool='llvm-strings'; fi
  fi
  if [[ -n "$strings_tool" ]]; then
    "$strings_tool" -a "$path" 2>"$dest/strings-errors.txt" | python3 "$script_dir/analyze-notes-strings.py" >"$dest/string-candidates.txt" || true
  elif [[ "$kind" == cache ]] && command -v ipsw >/dev/null 2>&1; then
    run_capture "$dest/cache-string-search.txt" ipsw dyld str "$path" NSXPCConnection NSXPC xpc_connection_create mach-lookup CoreHandwriting PencilKit
    python3 "$script_dir/analyze-notes-strings.py" <"$dest/cache-string-search.txt" >"$dest/string-candidates.txt"
  else
    printf 'TOOL_UNAVAILABLE: strings or ipsw cache string search\n' >"$dest/string-candidates.txt"
  fi
  printf '%s\t%s\t%s\n' "$kind" "$path" "$dest" >>"$manifest"
  printf 'Inspected %s: %s\n' "$kind" "$name"
}

index=0
for path in "${bins[@]}"; do
  ((index+=1))
  name="$(safe_name "$path")"
  inspect_one macho "$path" "$name" "$output_dir/$(printf '%03d' "$index")-$name"
done
for path in "${caches[@]}"; do
  ((index+=1))
  name="$(safe_name "$path")"
  inspect_one cache "$path" "$name" "$output_dir/$(printf '%03d' "$index")-$name"
done
for ((i=0; i<${#cache_images[@]}; i+=2)); do
  cache="${cache_images[$i]}"
  image="${cache_images[$((i+1))]}"
  ((index+=1))
  name="$(safe_name "$image")"
  dest="$output_dir/$(printf '%03d' "$index")-$name-cache-image"
  mkdir -p -- "$dest"
  if command -v ipsw >/dev/null 2>&1; then
    run_capture "$dest/cache-image-analysis.txt" ipsw dyld macho "$cache" "$image" \
      --loads --objc --objc-refs --swift --swift-all --symbols --demangle --strings
    if [[ $scan_xpc == true ]]; then
      run_capture "$dest/xpc-report.jsonl.log" ipsw nsxpc "$cache" --dylib "$image"
    fi
    printf 'Image path in cache: %s\nCache: %s\n' "$image" "$cache" >"$dest/overview.txt"
    printf 'cache-image\t%s\t%s\n' "$cache :: $image" "$dest" >>"$manifest"
  else
    printf 'TOOL_UNAVAILABLE: ipsw (needed for --cache-image)\n' >"$dest/cache-image-analysis.txt"
    printf 'Image path in cache: %s\nCache: %s\n' "$image" "$cache" >"$dest/overview.txt"
  fi
  printf 'Inspected dyld cache image: %s\n' "$image"
done
printf 'Reports: %s\n' "$output_dir"
