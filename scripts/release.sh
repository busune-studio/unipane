#!/bin/zsh
# Builds a release zip and writes the Homebrew cask for it.
# Usage: scripts/release.sh 0.2.0   (the tap checkout defaults to ../homebrew-tap; override with TAP_DIR)
# Then: tag v<version> and push, upload the zip with `gh release create`, push the cask in the tap.
set -euo pipefail

ROOT="${0:A:h:h}"
VERSION="${1:?usage: scripts/release.sh <version>}"
TAP="${TAP_DIR:-$ROOT/../homebrew-tap}"
cd "$ROOT"

sed -i '' -E "s|(<key>CFBundleShortVersionString</key><string>)[^<]*|\1$VERSION|" Resources/Info.plist
sed -i '' -E "s|(<key>CFBundleVersion</key><string>)[^<]*|\1$(git rev-list --count HEAD)|" Resources/Info.plist

HUB_RELEASE=1 ./scripts/build-app.sh >/dev/null
# The installed copy gets the new version number too.
./scripts/build-app.sh >/dev/null
mkdir -p dist
ZIP="dist/Unipane-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --keepParent build/release/Unipane.app "$ZIP"
SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"

mkdir -p "$TAP/Casks"
sed -e "s|@VERSION@|$VERSION|" -e "s|@SHA256@|$SHA|" packaging/unipane.rb > "$TAP/Casks/unipane.rb"

echo "$ZIP  sha256 $SHA"
echo "Cask: $TAP/Casks/unipane.rb"
