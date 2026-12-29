#!/bin/bash
# Shot.app を作る。
#
#   ./scripts/build-app.sh              # リリースビルド → build/Shot.app
#   SIGN_IDENTITY="Shot Dev" ./scripts/build-app.sh
#   INSTALL=1 ./scripts/build-app.sh    # ~/Applications にも入れる
#
# 署名について:
#   既定は「アドホック署名」（SIGN_IDENTITY="-"）。この場合、作り直すたびに
#   画面収録の許可をやり直す必要があります。キーチェーンアクセスで自己署名の
#   「コード署名」証明書を作り、その名前を SIGN_IDENTITY に渡すと、許可が引き継がれます。
#   手順は README.md を参照。
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

./scripts/check-no-network.sh

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf build/Shot.app
mkdir -p build/Shot.app/Contents/MacOS build/Shot.app/Contents/Resources
cp "$BIN_DIR/Shot" build/Shot.app/Contents/MacOS/Shot
cp Resources/Info.plist build/Shot.app/Contents/Info.plist

codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" build/Shot.app
codesign --verify --verbose=2 build/Shot.app

echo "できました: build/Shot.app"

if [[ "${INSTALL:-0}" == "1" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x Shot 2>/dev/null || true
  rm -rf "$HOME/Applications/Shot.app"
  cp -R build/Shot.app "$HOME/Applications/Shot.app"
  echo "インストールしました: ~/Applications/Shot.app"
  open "$HOME/Applications/Shot.app"
fi
