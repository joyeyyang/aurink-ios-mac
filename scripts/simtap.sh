#!/bin/bash
# Debug helper (not shipped): tap the front Simulator window at a DEVICE point and screenshot.
# Coordinates are device points (0,0 = top-left of the device screen). The mapping from device
# points to screen points is calibrated for a fit-to-screen Simulator window:
#   screen_pt = window_origin + offset + device_pt * scale
# Recalibrate with scripts/simcalib.py if the Simulator zoom changes.
#
#   scripts/simtap.sh <deviceX> <deviceY> [out.png] [deviceUDID]
set -euo pipefail

DX="${1:?device x}"; DY="${2:?device y}"; OUT="${3:-/tmp/tap.png}"
DEVICE="${4:-${DEVICE:-booted}}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAP="$ROOT/build/mactap"
[ -x "$TAP" ] || swiftc -O "$ROOT/scripts/mactap.swift" -o "$TAP"

GEO=$(osascript -e 'tell application "System Events" to tell process "Simulator" to get {position, size} of window 1')
WX=$(echo "$GEO" | awk -F'[ ,]+' '{print $(NF-3)}')
WY=$(echo "$GEO" | awk -F'[ ,]+' '{print $(NF-2)}')

# Device screen rect inside the window, in points (iPhone 17 Pro Max, fit-to-screen).
DEVW=440; DEVH=956
OFF_X=22; OFF_Y=76; SCR_W=349; SCR_H=759

read -r SX SY <<<"$(python3 -c "print(round($WX + $OFF_X + $DX * $SCR_W / $DEVW), round($WY + $OFF_Y + $DY * $SCR_H / $DEVH))")"

osascript -e 'tell application "Simulator" to activate' >/dev/null
sleep 0.3
"$TAP" "$SX" "$SY"
sleep 0.7
xcrun simctl io "$DEVICE" screenshot "$OUT" >/dev/null 2>&1
echo "tap device($DX,$DY) -> screen($SX,$SY) -> $OUT"
