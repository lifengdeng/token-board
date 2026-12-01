#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
store_key="${TOKEN_BOARD_CHROME_STORE_PUBLIC_KEY:-}"
if [[ -n "$store_key" ]] && ! printf '%s' "$store_key" | /usr/bin/base64 -D | /usr/bin/openssl pkey -pubin -inform DER -noout; then
  printf '%s\n' 'Expected the Chrome Web Store public key as one base64 line.' >&2
  exit 1
fi
output="$project/dist/Token Board.app"
macos="$output/Contents/MacOS"
resources="$output/Contents/Resources"
mkdir -p "$macos" "$resources/Browser Extension" "$resources/Provider Icons"
cp "$project/AppInfo.plist" "$output/Contents/Info.plist"
cp "$project/Resources/AppIcon-v4.icns" "$resources/AppIcon.icns"
cp "$project/Extension/"* "$resources/Browser Extension/"
if [[ -n "$store_key" ]]; then
  plutil -replace key -string "$store_key" "$resources/Browser Extension/manifest.json"
  plutil -insert TBChromeWebStoreEnabled -bool YES "$output/Contents/Info.plist"
fi
cp "$project/Resources/Provider Icons/"*.png "$resources/Provider Icons/"
xcrun clang -fobjc-arc -fblocks -O2 -mmacosx-version-min=13.0 -Wall -Wextra \
  -Wno-unused-parameter -Wno-deprecated-declarations -Wno-incompatible-pointer-types \
  -framework AppKit -framework ApplicationServices -framework Security -framework UserNotifications \
  "$project/Sources/main.m" "$project/Sources/Model.m" \
  "$project/Sources/Sources.m" "$project/Sources/Interface.m" -o "$macos/TokenBoard"
codesign --force --sign - "$output"
archive_dir="$(mktemp -d -t token-board-chrome)"
trap 'rm -rf -- "$archive_dir"' EXIT
cp "$project/Extension/"* "$archive_dir/"
plutil -remove key "$archive_dir/manifest.json"
(cd "$archive_dir" && /usr/bin/zip -q "$archive_dir/TokenBoard-Chrome.zip" manifest.json background.js readings.js popup.html popup.js)
mv -f "$archive_dir/TokenBoard-Chrome.zip" "$project/dist/TokenBoard-Chrome.zip"
# Refresh the bundle timestamp so Finder detects icon changes on rebuild.
touch "$output"
printf '%s\n' "$output"
