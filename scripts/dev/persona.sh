#!/bin/bash
# 架空の学習者の台帳で、アプリをシミュレータに入れて起動する(AI の返事はモック)。手元の Mac で画面を見ながら直す時に使う。
#
#   scripts/dev/persona.sh returning                # 3週間ぶりの人で起動(最後に作ったアプリを使う)
#   scripts/dev/persona.sh heavy --build            # ビルドし直してから起動
#   STRUIS_PERSONA_DEVICE="iPhone 18 Pro" scripts/dev/persona.sh fresh
#
# 学習者: fresh(始めたばかり)/ returning(3週間ぶり・復習の期限切れ)/ heavy(2か月・単元12個・記録400問)。
# 中身は strius/State/LedgerFixtures.swift の seedPersona。台帳はメモリの中なので、起動するたびに同じ状態から始まる。
# 間違いの多い人にする時は STRUIS_MOCK_TIMELINE_WRONG=1 を付ける。
set -euo pipefail
cd "$(dirname "$0")/../.."

persona="${1:-}"
case "$persona" in
  fresh|returning|heavy) ;;
  *) echo "使い方: $0 <fresh|returning|heavy> [--build]" >&2; exit 2 ;;
esac
device="${STRUIS_PERSONA_DEVICE:-iPhone 18 Pro}"

udid=$(xcrun simctl list devices available | grep -F "    $device (" | head -1 | grep -oE '[0-9A-F-]{36}')
[ -n "$udid" ] || { echo "シミュレータ「$device」がありません" >&2; exit 1; }
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b > /dev/null

settings=$(xcodebuild -project strius.xcodeproj -scheme strius -configuration Debug -destination "id=$udid" -showBuildSettings 2>/dev/null)
app="$(echo "$settings" | awk -F' = ' '/ TARGET_BUILD_DIR =/{print $2; exit}')/strius.app"
if [ "${2:-}" = "--build" ] || [ ! -d "$app" ]; then
  echo "ビルドしています…"
  xcodebuild build -project strius.xcodeproj -scheme strius -configuration Debug -destination "id=$udid" -quiet
fi

bundle=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")
xcrun simctl install "$udid" "$app"
SIMCTL_CHILD_STRUIS_DEVICE_TURNS=mock SIMCTL_CHILD_STRUIS_DEVICE_RUNTIME=0 \
SIMCTL_CHILD_STRUIS_MOCK_TIMELINE_WRONG="${STRUIS_MOCK_TIMELINE_WRONG:-0}" \
  xcrun simctl launch --terminate-running-process "$udid" "$bundle" -skip-onboarding "-persona-$persona" > /dev/null
echo "「$persona」の台帳で起動しました($device)"
