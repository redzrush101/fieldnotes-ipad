#!/usr/bin/env bash
set -euo pipefail

if [[ ${1:-} == --help ]]; then
  printf 'Usage: %s\nDownload and verify the iPad14,3 iPadOS 27.2.1 restore image in resources/firmware/.\n' "$0"
  exit 0
fi
if (($#)); then
  printf 'download-firmware: unexpected arguments\n' >&2
  exit 2
fi

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
firmware_dir="$repo/resources/firmware"
firmware="$firmware_dir/iPad14,3_27.2.1_24B156_Restore.ipsw"
digest=c18433c4048ddfa9dc870db549b6106fe9d59122ce19db6924e6bdada18a021e
url='https://updates.cdn-apple.com/2026FallFCS/72d70d37-4e01-4da9-bacd-f29031117c27/iPad14,3,iPad14,4,iPad14,5,iPad14,6_27.2.1_24B156_Restore.ipsw'

verify() {
  printf '%s  %s\n' "$digest" "$1" | sha256sum --check --status
}

mkdir -p -- "$firmware_dir"
if [[ ! -f $firmware ]]; then
  if [[ ! -f $firmware.part ]] || [[ $(wc -c <"$firmware.part") -lt 11723832868 ]]; then
    curl --fail --location --retry 3 --continue-at - --output "$firmware.part" "$url"
  fi
  if ! verify "$firmware.part"; then
    printf 'download-firmware: SHA-256 mismatch for %s\n' "$firmware.part" >&2
    exit 1
  fi
  mv -- "$firmware.part" "$firmware"
elif ! verify "$firmware"; then
  printf 'download-firmware: SHA-256 mismatch for %s\n' "$firmware" >&2
  exit 1
fi
printf '%s\n' "$firmware"
