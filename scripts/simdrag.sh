#!/bin/bash
# Debug helper (not shipped): drag on the front Simulator window between two DEVICE points.
#   scripts/simdrag.sh <x1> <y1> <x2> <y2> [out.png] [deviceUDID]
set -euo pipefail

X1="${1:?x1}"; Y1="${2:?y1}"; X2="${3:?x2}"; Y2="${4:?y2}"
OUT="${5:-/tmp/drag.png}"; DEVICE="${6:-${DEVICE:-booted}}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAP="$ROOT/build/mactap"
[ -x "$TAP" ] || swiftc -O "$ROOT/scripts/mactap.swift" -o "$TAP"

GEO=$(osascript -e 'tell application "System Events" to tell process "Simulator" to get {position, size} of window 1')
WX=$(echo "$GEO" | awk -F'[ ,]+' '{print $(NF-3)}')
WY=$(echo "$GEO" | awk -F'[ ,]+' '{print $(NF-2)}')
DEVW=440; DEVH=956
OFF_X=22; OFF_Y=76; SCR_W=349; SCR_H=759

map_pt() { python3 -c "print(round($WX + $OFF_X + $1 * $SCR_W / $DEVW), round($WY + $OFF_Y + $2 * $SCR_H / $DEVH))"; }
read -r SX1 SY1 <<<"$(map_pt "$X1" "$Y1")"
read -r SX2 SY2 <<<"$(map_pt "$X2" "$Y2")"

osascript -e 'tell application "Simulator" to activate' >/dev/null
sleep 0.3
"$TAP" "$SX1" "$SY1" "$SX2" "$SY2"
sleep 0.8
xcrun simctl io "$DEVICE" screenshot "$OUT" >/dev/null 2>&1
echo "drag ($X1,$Y1)->($X2,$Y2) -> $OUT"
