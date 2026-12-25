#!/bin/bash
# Downloads the large map, which is not in git, and checks that it is the right file.
# Does nothing if the file is already there.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")/.."

release="map-2026.12"
url="https://github.com/pashkowskii/AlertsMap/releases/download/$release/detail.bin"
map="AlertsMap/Resources/detail.bin"
checksum="scripts/map/detail.sha256"

fail() { printf '\nError: %s\n' "$1" >&2; exit 1; }
is_right() { [ -f "$map" ] && shasum -a 256 --status -c "$checksum"; }

if is_right; then exit 0; fi

echo "Downloading the large map, 17 MB…"
part="$map.part"
trap 'rm -f "$part"' EXIT
curl --fail --location --silent --show-error --proto '=https' --retry 3 --connect-timeout 20 --output "$part" "$url" ||
  fail "The large map was not downloaded. Check the internet connection and run this again."
# The file gets its name only after the check, so a damaged one is never used.
[ "$(shasum -a 256 < "$part" | awk '{ print $1 }')" = "$(awk '{ print $1 }' "$checksum")" ] ||
  fail "The downloaded map is damaged or is not the expected file. Run this again."
mv "$part" "$map"
