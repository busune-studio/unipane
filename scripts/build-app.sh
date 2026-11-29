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
# An Apple Development identity carries a Team ID, which keeps both privacy permissions and keychain access stable across rebuilds.
# The self-signed fallback keeps permissions but the keychain still re-prompts after each build.
# Signing by SHA-1 avoids "ambiguous identity" errors when the same certificate was imported more than once.
identity_hash() {
  security find-identity -v -p codesigning | awk -v name="$1" 'index($0, "\"" name) { print $2; exit }'
}
HASH="$(identity_hash "Apple Development:")"
[[ -z "$HASH" ]] && HASH="$(identity_hash "Hub Local Signing")"
if [[ -n "$HASH" ]]; then
  codesign --force --sign "$HASH" "$APP"
else
  echo "warning: no signing identity found, signing ad-hoc" >&2
  codesign --force --sign - "$APP"
fi

echo "$APP"
