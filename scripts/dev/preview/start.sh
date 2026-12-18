#!/bin/bash
# Struis のプレビュー専用シミュレータだけを使う。
set -euo pipefail
cd "$(dirname "$0")/../../.."
export PYTHONDONTWRITEBYTECODE=1
port="${STRUIS_PREVIEW_PORT:-3324}"
if curl -fsS --max-time 2 "http://localhost:$port/screens" 2>/dev/null | grep -q '"on-grade"'; then
    echo "http://localhost:$port/"
    exit 0
fi
derived="${STRUIS_PREVIEW_DERIVED:-$HOME/Library/Developer/Xcode/DerivedData/StruisPreview}"
xcodebuild build -project strius.xcodeproj -scheme strius -configuration Debug -jobs 3 \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$derived" ARCHS="$(uname -m)" -quiet
app="$derived/Build/Products/Debug-iphonesimulator/strius.app"
ids="$(cd scripts/dev/preview && python3 - <<'PY'
import json
from screens import DEVICES, sim
runtimes=json.loads(sim('list','runtimes','available','-j'))['runtimes']
ios=[r for r in runtimes if r['identifier'].startswith('com.apple.CoreSimulator.SimRuntime.iOS-')]
rt=max(ios,key=lambda r:tuple(map(int,r['version'].split('.'))))
available=json.loads(sim('list','devices','available','-j'))['devices']
types=json.loads(sim('list','devicetypes','-j'))['devicetypes']
for key, name in DEVICES.items():
    known=[d for ds in available.values() for d in ds if d['name']==name]
    if len(known)>1: raise SystemExit(name+' が複数あります')
    if known:
        print(known[0]['udid'])
    else:
        preferred='iPhone 18 Pro' if key=='phone' else 'iPad (A16)'
        supported={t['identifier'] for t in rt['supportedDeviceTypes']}
        candidates=[t for t in types if t['identifier'] in supported and t['productFamily']==('iPhone' if key=='phone' else 'iPad')]
        chosen=next((t for t in candidates if t['name']==preferred), candidates[0])
        print(sim('create',name,chosen['identifier'],rt['identifier']))
PY
)"
owned=()
cleanup_preview() {
    for id in "${owned[@]:-}"; do
        if [[ -n "$id" ]]; then npx --yes serve-sim@0.1.50 --kill "$id" >/dev/null 2>&1 || true; fi
    done
}
trap cleanup_preview EXIT
trap 'exit 130' INT TERM HUP
mirror_port=$((port+1))
for id in $ids; do
    xcrun simctl bootstatus "$id" -b
    xcrun simctl install "$id" "$app"
    npx --yes serve-sim@0.1.50 --kill "$id" >/dev/null 2>&1 || true
    owned+=("$id")
    npx --yes serve-sim@0.1.50 "$id" --panes none --fit --port "$mirror_port" &
    mirror_port=$((mirror_port+1))
done
python3 scripts/dev/preview/server.py
