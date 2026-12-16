#!/bin/bash
# 架空の学習者ごとに「待ち」と「手数」を測る(striusUITests/ComfortProbeUITests)。手元の Mac で流す計測の道具。
#
#   scripts/dev/comfort.sh                 # 3人とも(fresh returning heavy)
#   scripts/dev/comfort.sh returning       # 1人だけ
#
# 結果は $STRUIS_COMFORT_OUT(既定: $TMPDIR/struis-comfort/<日時>)に、学習者ごとの JSON、行き止まりの画面、
# まとめの表(summary.md)を書く。シミュレータは $STRUIS_COMFORT_DEVICE(既定: iPhone 17)。
set -euo pipefail
cd "$(dirname "$0")/../.."

device="${STRUIS_COMFORT_DEVICE:-iPhone 17}"
out="${STRUIS_COMFORT_OUT:-${TMPDIR:-/tmp}/struis-comfort/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$out"

personas=("$@")
[ ${#personas[@]} -eq 0 ] && personas=(fresh returning heavy)
only=()
for persona in "${personas[@]}"; do
  case "$persona" in
    fresh) only+=(-only-testing:striusUITests/ComfortProbeUITests/testFresh) ;;
    returning) only+=(-only-testing:striusUITests/ComfortProbeUITests/testReturning) ;;
    heavy) only+=(-only-testing:striusUITests/ComfortProbeUITests/testHeavy) ;;
    *) echo "知らない学習者: $persona(fresh / returning / heavy)" >&2; exit 2 ;;
  esac
done

echo "計測: ${personas[*]} → $out"
set +e
TEST_RUNNER_STRUIS_COMFORT_OUT="$out" TEST_RUNNER_STRUIS_PROBE_DIR="$out/probe" \
  xcodebuild test -project strius.xcodeproj -scheme strius \
  -destination "platform=iOS Simulator,name=$device" -parallel-testing-enabled NO \
  "${only[@]}" > "$out/xcodebuild.log" 2>&1
status=$?
set -e
if ! ls "$out"/*.json > /dev/null 2>&1; then
  echo "結果がありません(xcodebuild の終わり方: $status)。$out/xcodebuild.log を見てください。" >&2
  grep -E "error:|\*\* TEST" "$out/xcodebuild.log" | head -20 >&2 || true
  exit 1
fi

python3 - "$out" <<'EOF'
import json, statistics, sys
from pathlib import Path

out = Path(sys.argv[1])
order = ["起動→⑴", "送る→次の問題", "引く→カメラ", "シャッター→ページの結果", "次へ→次のページの⑴"]
names = {"fresh": "始めたばかり", "returning": "3週間ぶり・間違い続き", "heavy": "2か月使い込んだ"}
lines = ["# 待ちと手数(モックの AI。秒は中央値 / 最大)", "",
         "| 学習者 | 解いたページ | " + " | ".join(order) + " | 1ページの手数 |",
         "|---|---|" + "---|" * (len(order) + 1)]
notes = []
for path in sorted(out.glob("*.json")):
    report = json.loads(path.read_text())
    persona = report["persona"]
    cells = []
    for name in order:
        seconds = [s["seconds"] for s in report["steps"] if s["name"] == name]
        cells.append(f"{statistics.median(seconds):.1f} / {max(seconds):.1f}" if seconds else "―")
    page_taps = sum(s["taps"] for s in report["steps"] if s["name"] != "起動→⑴")
    per_page = f"{page_taps / report['pages']:.1f}" if report["pages"] else "―"
    lines.append(f"| {names.get(persona, persona)} | {report['pages']} | " + " | ".join(cells) + f" | {per_page} |")
    notes += [f"- {names.get(persona, persona)}: {note}" for note in dict.fromkeys(report["notes"])]
if notes:
    lines += ["", "## 気づいたこと", ""] + notes
summary = "\n".join(lines) + "\n"
(out / "summary.md").write_text(summary)
print(summary)
EOF
echo "まとめ: $out/summary.md"
