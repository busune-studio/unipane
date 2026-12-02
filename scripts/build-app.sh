#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
CONFIG="${1:-release}"
APP="$ROOT/build/${HUB_RELEASE:+release/}Unipane.app"

cd "$ROOT"
# HUB_RELEASE=1 (scripts/release.sh): universal binary for Intel and Apple silicon, signed ad-hoc so no personal
# certificate (and the email in it) ships inside the public download.
ARCHS=()
[[ -n "${HUB_RELEASE:-}" ]] && ARCHS=(--arch arm64 --arch x86_64)
swift build -c "$CONFIG" "${ARCHS[@]}"
BIN="$(swift build -c "$CONFIG" "${ARCHS[@]}" --show-bin-path)/Hub"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Unipane"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Regenerate with: swift scripts/make-icon.swift icon.png, then sips + iconutil into Resources/AppIcon.icns.
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$APP/Contents/Resources/Pets" && cp -R "$ROOT/Resources/Pets" "$APP/Contents/Resources/Pets"
# An Apple Development identity carries a Team ID, which keeps both privacy permissions and keychain access stable across rebuilds.
# The self-signed fallback keeps permissions but the keychain still re-prompts after each build.
# Signing by SHA-1 avoids "ambiguous identity" errors when the same certificate was imported more than once.
# Only the login keychain is searched: a copy imported into the System keychain has a private key codesign can't use.
LOGIN_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
identity_hash() {
  security find-identity -v -p codesigning "$LOGIN_KEYCHAIN" | awk -v name="$1" 'index($0, "\"" name) { print $2; exit }'
}
HASH=""
if [[ -z "${HUB_RELEASE:-}" ]]; then
  HASH="$(identity_hash "Apple Development:")"
  [[ -z "$HASH" ]] && HASH="$(identity_hash "Hub Local Signing")"
fi
if [[ -n "${HUB_RELEASE:-}" ]]; then
  codesign --force --sign - "$APP"
elif [[ -z "$HASH" ]] || ! codesign --force --keychain "$LOGIN_KEYCHAIN" --sign "$HASH" "$APP"; then
  echo "warning: signing with a certificate failed, signing ad-hoc (permissions will re-prompt after each build)" >&2
  codesign --force --sign - "$APP"
fi

# Local builds move into /Applications, which is the copy that runs and holds the permissions. None stays in build/,
# so Spotlight and Finder can't open an older second copy.
if [[ -z "${HUB_RELEASE:-}" ]]; then
  rm -rf /Applications/Unipane.app
  ditto "$APP" /Applications/Unipane.app
  rm -rf "$APP"
  APP=/Applications/Unipane.app
fi

echo "$APP"
