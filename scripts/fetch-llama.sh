#!/bin/sh
# Downloads the llama.cpp xcframework (release b12413) into Vendor/llama.xcframework.
# Needed to build the app with on-device GGUF polish (LlamaCppBridge). Without it the
# code compiles with the bridge disabled and polish falls back to rules.
set -e
cd "$(dirname "$0")/.."
URL="https://github.com/ggml-org/llama.cpp/releases/download/b12413/llama-b12413-xcframework.zip"
rm -rf Vendor/llama.xcframework /tmp/llama-xc
mkdir -p Vendor /tmp/llama-xc
curl -fL --retry 3 -o /tmp/llama-xc/l.zip "$URL"
unzip -q /tmp/llama-xc/l.zip -d /tmp/llama-xc
XC=$(find /tmp/llama-xc -maxdepth 3 -name "llama.xcframework" -type d | head -1)
[ -n "$XC" ] || { echo "llama.xcframework not found in zip"; ls -R /tmp/llama-xc | head -40; exit 1; }
mv "$XC" Vendor/llama.xcframework
echo "installed Vendor/llama.xcframework"
