#!/bin/sh
# Downloads the whisper.cpp xcframework (release b4938) into Vendor/whisper.xcframework.
# Needed to build the app with on-phone Whisper. Without it the code compiles as the stub engine.
set -e
cd "$(dirname "$0")/.."
URL="https://github.com/ggml-org/whisper.cpp/releases/download/b4938/whisper-b4938-xcframework.zip"
rm -rf Vendor/whisper.xcframework /tmp/whisper-xc
mkdir -p Vendor /tmp/whisper-xc
curl -fL --retry 3 -o /tmp/whisper-xc/w.zip "$URL"
unzip -q /tmp/whisper-xc/w.zip -d /tmp/whisper-xc
XC=$(find /tmp/whisper-xc -maxdepth 3 -name "whisper.xcframework" -type d | head -1)
[ -n "$XC" ] || { echo "whisper.xcframework not found in zip"; ls -R /tmp/whisper-xc | head -40; exit 1; }
mv "$XC" Vendor/whisper.xcframework
echo "installed Vendor/whisper.xcframework"
