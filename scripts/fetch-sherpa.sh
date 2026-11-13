#!/bin/bash
# Fetches the prebuilt sherpa-onnx iOS/macOS xcframeworks and its C header.
# Result: Vendor/sherpa-onnx.xcframework, Vendor/onnxruntime.xcframework and
# Vendor/SherpaOnnxC/c-api.h (next to module.modulemap). Then, in the Xcode targets, add
# SWIFT_INCLUDE_PATHS = $(SRCROOT)/Vendor/SherpaOnnxC and link both xcframeworks (+ libc++).
# NOT yet verified in CI; check the release asset name for the version you pick.
set -euo pipefail
VERSION="${SHERPA_VERSION:-v1.12.14}"
mkdir -p Vendor && cd Vendor
curl -fL -o sherpa-ios.tar.bz2 "https://github.com/k2-fsa/sherpa-onnx/releases/download/${VERSION}/sherpa-onnx-${VERSION}-ios.tar.bz2"
tar xjf sherpa-ios.tar.bz2
find . -name c-api.h | head -1 | xargs -I{} cp {} SherpaOnnxC/c-api.h
echo "done"
