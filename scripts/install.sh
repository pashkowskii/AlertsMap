#!/bin/bash
# Builds Alerts Map and installs or updates it in /Applications.
# The token and the settings are never touched.
set -euo pipefail
# Only the tools of macOS: the same ones from Homebrew may work differently.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")/.."

app="/Applications/Alerts Map.app"
staged="/Applications/.Alerts Map.new.app"
old="/Applications/.Alerts Map.old.app"
bundle_id="io.github.pashkowskii.AlertsMap"
# Not in the folder of the project: signing fails in a folder that iCloud synchronizes.
build="$HOME/Library/Caches/$bundle_id.build"
built="$build/Build/Products/Release/AlertsMap.app"
log="$build/build.log"

fail() { printf '\nError: %s\n' "$1" >&2; exit 1; }
identifier() { /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Contents/Info.plist"; }
at_least() { printf '%s\n%s\n' "$2" "$1" | sort -V -C; }

# Everything that can be missing is checked before the first change.

[ "$(id -u)" -ne 0 ] || fail "Run this without sudo."

macos="$(sw_vers -productVersion)"
# The app itself runs on macOS 15.4, but Xcode 26 needs 15.6.
at_least "$macos" 15.6 || fail "The installation needs macOS 15.6 or newer. This Mac has $macos."

if [ -e "$app" ] && [ "$(identifier "$app")" != "$bundle_id" ]; then
  fail "$app is a different app. Nothing was changed."
fi
[ -w /Applications ] || fail "Your user cannot add apps to /Applications. Run this as an administrator of the Mac."

if ! xcodebuild -version >/dev/null 2>&1; then
  # Xcode may be installed while the smaller Command Line Tools are the chosen ones.
  xcode="/Applications/Xcode.app"
  [ -d "$xcode" ] || xcode="$(mdfind 'kMDItemCFBundleIdentifier == "com.apple.dt.Xcode"' | awk 'NR == 1')"
  [ -n "$xcode" ] || fail "Xcode is not found. Install it from the App Store, open it once and run this again."
  export DEVELOPER_DIR="$xcode/Contents/Developer"
  xcodebuild -version >/dev/null 2>&1 || fail "Xcode is not ready. Open it once, wait until it finishes its installation and run this again."
fi
xcode_version="$(xcodebuild -version | awk 'NR == 1 { print $2 }')"
at_least "$xcode_version" 26.0 || fail "Alerts Map needs Xcode 26.0 or newer. This Mac has $xcode_version. Update it in the App Store."

mkdir -p "$build"
[ "$(df -Pk "$build" | awk 'NR == 2 { print $4 }')" -gt 3000000 ] || fail "The build needs 3 GB of free space on the disk."

# macOS ties the permissions to the certificate, so every update needs the same one.
# An Apple certificate is used if there is one. Otherwise the script makes its own, once for this Mac.
own_name="Alerts Map local signing"
own_identity() { security find-identity -p codesigning | awk -v name="\"$own_name\"" 'index($0, name) && !found { print $2; found = 1 }'; }
# Only a certificate that is valid now: an expired one may belong to another team.
apple_identity() { security find-identity -v -p codesigning | awk '/"Apple Development/ && !found { print $2; found = 1 }'; }
team_of() {
  security find-certificate -a -c "Apple Development" -Z -p |
    awk -v hash="$1" '/^SHA-1 hash:/ { wanted = ($3 == hash) } wanted && /^-----BEGIN/, /^-----END/' |
    openssl x509 -noout -subject | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p'
}

# The certificate is not added to the trusted ones, and its private key cannot be exported from the keychain.
make_own_identity() (
  folder="$(mktemp -d)" || exit 1
  trap 'rm -rf "$folder"' EXIT
  password="$(uuidgen)"
  cat > "$folder/request.cnf" <<EOF
[req]
distinguished_name = name
x509_extensions = usage
prompt = no
[name]
CN = $own_name
[usage]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
  openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$folder/request.cnf" \
    -keyout "$folder/key.pem" -out "$folder/certificate.pem" 2>/dev/null &&
    openssl pkcs12 -export -name "$own_name" -passout "pass:$password" \
      -inkey "$folder/key.pem" -in "$folder/certificate.pem" -out "$folder/identity.p12" &&
    security import "$folder/identity.p12" -P "$password" -x -T /usr/bin/codesign >/dev/null
)

own=""
apple="$(apple_identity)"
if [ -e Config/Local.xcconfig ]; then
  if [ -z "$apple" ] && grep -q "Apple Development" Config/Local.xcconfig; then
    fail "Your Apple certificate is missing or has expired. Make a new one in Xcode → Settings → Accounts → Manage Certificates. To install without it, delete the file Config/Local.xcconfig. Then run this again."
  fi
elif [ -n "$apple" ]; then
  team="$(team_of "$apple")"
  [ -n "$team" ] || fail "The team of the \"Apple Development\" certificate is not found. Nothing was changed."
  printf 'CODE_SIGN_IDENTITY = Apple Development\nDEVELOPMENT_TEAM = %s\n' "$team" > Config/Local.xcconfig
  echo "Your Apple certificate is used. The team $team is saved in Config/Local.xcconfig."
else
  own="$(own_identity)"
  if [ -z "$own" ]; then
    make_own_identity || fail "The certificate was not made. Nothing was changed."
    own="$(own_identity)"
    [ -n "$own" ] || fail "The new certificate is not found in the keychain. Nothing was changed."
    echo "The certificate \"$own_name\" is saved in your login keychain. Keep it: updates need the same one."
  fi
fi

# 17 MB that are not in git. Does nothing if the right file is already there.
scripts/fetch-map.sh || exit 1

echo "Building… The first time takes several minutes."
if ! xcodebuild -project AlertsMap.xcodeproj -scheme AlertsMap -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$build" -quiet build > "$log" 2>&1; then
  grep -E "error:|agreed to the Xcode license" "$log" | grep -v "exit code 0" | sort -u | tail -n 10 >&2 || true
  fail "The build did not work. Nothing was changed. Check the internet connection, open Xcode once and run this again. All messages are in $log"
fi

if [ -n "$own" ]; then
  echo "Signing… If macOS asks for the password of the keychain, enter the password of your Mac and choose Always Allow."
  # The entitlements of the project have to be named again, or the app could not ask for the location.
  codesign --force --options runtime --timestamp=none --entitlements AlertsMap/AlertsMap.entitlements --sign "$own" "$built" 2>> "$log" ||
    fail "Signing did not work. Nothing was changed. Run this again and choose Always Allow."
fi

codesign --verify --deep --strict "$built" || fail "The signature is not valid. Nothing was changed."
# Permissions are tied to the certificate, so an ad-hoc signature would lose them.
authority="Apple Development"
[ -z "$own" ] || authority="$own_name"
signature="$(codesign -dvv "$built" 2>&1)"
[[ "$signature" == *"Authority=$authority"* ]] || fail "The build is not signed with the certificate \"$authority\". Nothing was changed."

echo "Installing…"
rm -rf "$staged" "$old"
# Moved, not copied: macOS must not find a second app with the same identifier.
mv "$built" "$staged"
executable="$app/Contents/MacOS/AlertsMap"
if pkill -f "^$executable"; then
  for _ in $(seq 50); do pgrep -f "^$executable" >/dev/null || break; sleep 0.1; done
  if pgrep -f "^$executable" >/dev/null; then rm -rf "$staged"; fail "Alerts Map is still running. Quit it and run this again."; fi
fi
# The old version is deleted only after the new one is in its place.
if [ -e "$app" ] && ! mv "$app" "$old"; then
  rm -rf "$staged"
  open "$app" || true
  fail "macOS did not let Terminal replace the app. Allow Terminal in System Settings → Privacy & Security → App Management and run this again."
fi
if ! mv "$staged" "$app"; then
  rm -rf "$staged"
  if [ -e "$old" ]; then mv "$old" "$app"; open "$app" || true; fi
  fail "The app was not moved to /Applications. An older version, if there was one, stays."
fi
rm -rf "$old"

version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")"
# Without an Apple team macOS allows the token to one build only, not to all builds with the same certificate.
[ -z "$own" ] || echo "If macOS asks to let AlertsMap use \"Alerts Map: alerts.in.ua token\", enter the password of your Mac and choose Always Allow. Until then no alerts arrive."
open "$app" || fail "Alerts Map $version is installed but did not start. Open it from the Applications folder."
for _ in $(seq 50); do pgrep -f "^$executable" >/dev/null && break; sleep 0.2; done
pgrep -f "^$executable" >/dev/null || fail "Alerts Map $version is installed but did not start. Open it from the Applications folder."
printf '\nDone. Alerts Map %s is installed and running. Its icon is in the menu bar at the top of the screen.\n' "$version"
