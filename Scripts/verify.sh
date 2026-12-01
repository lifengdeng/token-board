#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"
app="$project/dist/Token Board.app/Contents/MacOS/TokenBoard"
[ -x "$app" ] || ./Scripts/build.sh
test_dir="$(mktemp -d -t token-board-tests)"
node "$project/Tests/readings.cjs"
node "$project/Tests/browser-refresh.cjs"
python3 "$project/Tests/bridge.py" "$app"
xcrun clang -fobjc-arc -fblocks -O2 -mmacosx-version-min=13.0 \
  -Wno-deprecated-declarations -Wno-incompatible-pointer-types -I "$project/Sources" \
  -framework AppKit -framework ApplicationServices -framework Security -framework UserNotifications \
  "$project/Tests/verify.m" "$project/Sources/Model.m" \
  "$project/Sources/Sources.m" "$project/Sources/Interface.m" -o "$test_dir/verify"
TOKEN_BOARD_DATA_DIR="$test_dir/data" "$test_dir/verify"
if command -v codex >/dev/null 2>&1 || [ -d /Applications/ChatGPT.app ]; then
  TOKEN_BOARD_DATA_DIR="$test_dir/data" "$app" --verify-codex
fi
