#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
CONFIG="${1:-release}"
APP="$ROOT/build/Hub.app"

cd "$ROOT"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Hub"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hub"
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
HASH="$(identity_hash "Apple Development:")"
[[ -z "$HASH" ]] && HASH="$(identity_hash "Hub Local Signing")"
if [[ -z "$HASH" ]] || ! codesign --force --keychain "$LOGIN_KEYCHAIN" --sign "$HASH" "$APP"; then
  echo "warning: signing with a certificate failed, signing ad-hoc (permissions will re-prompt after each build)" >&2
  codesign --force --sign - "$APP"
fi

echo "$APP"
