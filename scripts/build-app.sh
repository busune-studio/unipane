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
IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)"
[[ -z "$IDENTITY" ]] && IDENTITY="Hub Local Signing"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "warning: '$IDENTITY' not found, signing ad-hoc" >&2
  codesign --force --sign - "$APP"
fi

echo "$APP"
