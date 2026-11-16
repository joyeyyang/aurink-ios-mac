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

# whisper.framework and llama.framework both ship ggml's public headers, at
# different ggml versions. Swift loads every imported Clang module into one AST
# context, so importing both (WhisperASREngine + LlamaCppBridge) trips the
# module ODR checker on ggml's enums. whisper's public API only exposes two
# ggml callback typedefs (identical in both versions, and unused by our code),
# so we overwrite whisper's public ggml/gguf headers with llama's: identical
# definitions, no ODR conflict, binaries untouched.
if [ ! -d Vendor/llama.xcframework ]; then
  sh scripts/fetch-llama.sh
fi
LH=$(find Vendor/llama.xcframework -name ggml.h -path "*ios-arm64/*" | head -1)
LH=$(dirname "$LH")
for H in $(find Vendor/whisper.xcframework -type d -name Headers); do
  cp "$LH"/ggml*.h "$LH"/gguf.h "$H"/
done
echo "installed Vendor/whisper.xcframework (ggml headers aligned to llama b12413)"
