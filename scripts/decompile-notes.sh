#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'HELP'
Usage: scripts/decompile-notes.sh MACH_O ADDRESS [ADDRESS ...]

Pass unslid hexadecimal function entry addresses with the 0x prefix.
Run inside nix develop .#decompile. Reports are kept under resources/.
HELP
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  usage
  exit 0
fi
if (($# < 2)) || [[ ! -f $1 ]]; then
  usage >&2
  exit 2
fi
command -v rizin >/dev/null || {
  printf 'decompile-notes: enter nix develop .#decompile first\n' >&2
  exit 2
}

binary=$(realpath -e -- "$1")
shift
for address; do
  if [[ ! $address =~ ^0x[[:xdigit:]]{1,16}$ ]]; then
    printf 'decompile-notes: invalid hexadecimal function entry %s\n' "$address" >&2
    exit 2
  fi
done

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
output="$repo_root/resources/decompilation"
mkdir -p -- "$output"
report_dir=$(mktemp -d "$output/$(basename -- "$binary").XXXXXXXX")
printf 'Input: %s\n' "$binary" >"$report_dir/input.txt"
printf 'Decompilation reports: %s\n' "$report_dir"
status=0
for address; do
  if ! rizin -q -N -e scr.color=0 -e bin.relocs.apply=true \
      -c "af @ $address; pdg @ $address" "$binary" \
      >"$report_dir/$address.c.txt" 2>"$report_dir/$address.log" ||
      [[ ! -s $report_dir/$address.c.txt ]] ||
      grep -q '^ERROR:' "$report_dir/$address.log"; then
    printf 'decompile-notes: unable to recover pseudocode at %s\n' "$address" >&2
    status=1
  fi
done
exit "$status"
