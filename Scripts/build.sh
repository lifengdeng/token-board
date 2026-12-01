#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
store_key="${TOKEN_BOARD_CHROME_STORE_PUBLIC_KEY:-}"
if [[ -n "$store_key" ]] && ! printf '%s' "$store_key" | /usr/bin/base64 -D | /usr/bin/openssl pkey -pubin -inform DER -noout; then
  printf '%s\n' 'Expected the Chrome Web Store public key as one base64 line.' >&2
  exit 1
fi

arch="$(uname -m)"
target="${arch}-apple-macosx13.0"
output="$project/dist/Token Board.app"
macos="$output/Contents/MacOS"
resources="$output/Contents/Resources"
build_tmp="$(mktemp -d -t token-board-build)"
trap 'rm -rf -- "$build_tmp"' EXIT

mkdir -p "$macos" "$resources/Browser Extension" "$resources/Provider Icons"
cp "$project/AppInfo.plist" "$output/Contents/Info.plist"
cp "$project/Resources/AppIcon-v5.icns" "$resources/AppIcon.icns"
cp "$project/Extension/"* "$resources/Browser Extension/"
if [[ -n "$store_key" ]]; then
  plutil -replace key -string "$store_key" "$resources/Browser Extension/manifest.json"
  plutil -insert TBChromeWebStoreEnabled -bool YES "$output/Contents/Info.plist"
fi
cp "$project/Resources/Provider Icons/"*.png "$resources/Provider Icons/"

# 1. Build TokenBoardCore as a static module library
xcrun swiftc -O -whole-module-optimization -target "$target" -parse-as-library \
  -emit-module -emit-module-path "$build_tmp/TokenBoardCore.swiftmodule" \
  -emit-object -module-name TokenBoardCore \
  "$project/Sources/TokenBoardCore/Models/"*.swift \
  "$project/Sources/TokenBoardCore/Storage/"*.swift \
  "$project/Sources/TokenBoardCore/Bridge/"*.swift \
  "$project/Sources/TokenBoardCore/Providers/"*.swift \
  -o "$build_tmp/TokenBoardCore.o"
/usr/bin/ar rcs "$build_tmp/libTokenBoardCore.a" "$build_tmp/TokenBoardCore.o"

# 2. Build TokenBoard executable linking TokenBoardCore statically (single relocatable binary)
xcrun swiftc -O -target "$target" \
  -I "$build_tmp" -L "$build_tmp" -lTokenBoardCore \
  -framework AppKit -framework SwiftUI -framework Security -framework UserNotifications \
  "$project/Sources/TokenBoardApp/"*.swift \
  "$project/Sources/TokenBoardApp/Panels/"*.swift \
  "$project/Sources/TokenBoardApp/Views/"*.swift \
  -o "$macos/TokenBoard"

codesign --force --sign - "$output"

archive_dir="$build_tmp/chrome-zip"
mkdir -p "$archive_dir"
cp "$project/Extension/"* "$archive_dir/"
plutil -remove key "$archive_dir/manifest.json"
(cd "$archive_dir" && /usr/bin/zip -q "$archive_dir/TokenBoard-Chrome.zip" manifest.json background.js readings.js popup.html popup.js icon-16.png icon-32.png icon-48.png icon-128.png)
mv -f "$archive_dir/TokenBoard-Chrome.zip" "$project/dist/TokenBoard-Chrome.zip"

# Refresh the bundle timestamp so Finder detects icon changes on rebuild.
touch "$output"
printf '%s\n' "$output"
