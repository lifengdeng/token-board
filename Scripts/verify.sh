#!/bin/bash
set -euo pipefail
project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"

arch="$(uname -m)"
target="${arch}-apple-macosx13.0"
test_dir="$(mktemp -d -t token-board-tests)"
trap 'rm -rf -- "$test_dir"' EXIT

# 1. Fresh build of the macOS app bundle
./Scripts/build.sh >/dev/null
app="$project/dist/Token Board.app/Contents/MacOS/TokenBoard"

# 2. Build and run Swift core unit tests (no Xcode / XCTest required)
xcrun swiftc -O -whole-module-optimization -target "$target" -parse-as-library \
  -emit-module -emit-module-path "$test_dir/TokenBoardCore.swiftmodule" \
  -emit-object -module-name TokenBoardCore \
  "$project/Sources/TokenBoardCore/Models/"*.swift \
  "$project/Sources/TokenBoardCore/Storage/"*.swift \
  "$project/Sources/TokenBoardCore/Bridge/"*.swift \
  "$project/Sources/TokenBoardCore/Providers/"*.swift \
  -o "$test_dir/TokenBoardCore.o"
/usr/bin/ar rcs "$test_dir/libTokenBoardCore.a" "$test_dir/TokenBoardCore.o"
xcrun swiftc -O -target "$target" \
  -I "$test_dir" -L "$test_dir" -lTokenBoardCore \
  -framework Security -framework UserNotifications \
  "$project/Tests/TokenBoardTests/main.swift" \
  -o "$test_dir/TokenBoardTests"
TOKEN_BOARD_DATA_DIR="$test_dir/swift-data" "$test_dir/TokenBoardTests"

# 3. Chrome extension parser and API-first/DOM-fallback refresh tests
node "$project/Tests/readings.cjs"
node "$project/Tests/browser-refresh.cjs"

# 4. Native Messaging & Claude statusline end-to-end integration tests
python3 "$project/Tests/bridge.py" "$app"

# 5. SwiftUI demo rendering smoke test
"$app" --capture-demo "$test_dir/preview"
test -s "$test_dir/preview/overview.png"
test -s "$test_dir/preview/overview-dark.png"
test -s "$test_dir/preview/accounts.png"

# 6. Optional Codex App Server handshake verification when Codex/ChatGPT is installed
if command -v codex >/dev/null 2>&1 || [ -d /Applications/ChatGPT.app ]; then
  TOKEN_BOARD_DATA_DIR="$test_dir/codex-data" "$app" --verify-codex
fi

printf '%s\n' "All Token Board verifications passed."
