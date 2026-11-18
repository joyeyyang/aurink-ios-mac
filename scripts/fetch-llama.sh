#!/bin/sh
# Builds llama.cpp (b12413) from source into Vendor/llama.xcframework with the
# exact layout the Xcode project force_loads:
#
#   Vendor/llama.xcframework/ios-arm64/libllama-all.a            (iPhone)
#   Vendor/llama.xcframework/ios-arm64-simulator/libllama-all.a  (iOS Simulator, Apple silicon)
#   Vendor/llama.xcframework/macos-arm64/libllama-all.a          (macOS, Apple silicon)
#
# libllama-all.a is one static archive: libllama + libggml + libggml-base +
# libggml-cpu + libggml-metal + libggml-blas, combined with libtool. The Metal
# shaders are embedded into libggml-metal (GGML_METAL_EMBED_LIBRARY=ON), so no
# .metallib is needed at runtime. Headers are NOT produced here: they are
# vendored in the repo at Vendor/llama/include (same b12413 tag) and are on
# HEADER_SEARCH_PATHS already.
#
# Requires: macOS with Xcode and cmake (brew install cmake). Takes a few
# minutes per slice. Safe to re-run; always rebuilds from a clean tree.
set -e

TAG=b12413
IOS_MIN=17.0    # matches IPHONEOS_DEPLOYMENT_TARGET in the project
MACOS_MIN=14.0  # matches MACOSX_DEPLOYMENT_TARGET in the project

if [ "$(uname -s)" != "Darwin" ]; then
    echo "fetch-llama.sh must run on macOS (it builds with Xcode)." >&2
    exit 1
fi
command -v cmake >/dev/null 2>&1 || { echo "cmake is required: brew install cmake" >&2; exit 1; }
command -v xcrun  >/dev/null 2>&1 || { echo "Xcode command line tools are required." >&2; exit 1; }

REPO=$(cd "$(dirname "$0")/.." && pwd)   # repo root

WORK=$(mktemp -d "${TMPDIR:-/tmp}/aurink-llama-build.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

echo "Downloading llama.cpp $TAG source..."
curl -fL --retry 3 -o src.tar.gz "https://github.com/ggml-org/llama.cpp/archive/refs/tags/$TAG.tar.gz"
tar xzf src.tar.gz
mv "llama.cpp-$TAG" src
cd src

JOBS=$(sysctl -n hw.logicalcpu 2>/dev/null || echo 4)
COMMON_FLAGS="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument"

configure() {
    # $1 = build dir, $2 = sdk (iphoneos|iphonesimulator|macosx), $3 = min OS version
    _extra=""
    case "$2" in
        iphoneos|iphonesimulator)
            # note: unquoted $_extra below is deliberate word splitting
            _extra="-DCMAKE_SYSTEM_NAME=iOS -DIOS=ON -DCMAKE_OSX_SYSROOT=$2 -DGGML_METAL_TARGET_OS=ios -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS=$2 -DMTMD_VIDEO=OFF"
            ;;
    esac
    cmake -B "$1" -G Xcode \
        -DBUILD_SHARED_LIBS=OFF \
        -DLLAMA_BUILD_APP=OFF \
        -DLLAMA_BUILD_COMMON=OFF \
        -DLLAMA_BUILD_EXAMPLES=OFF \
        -DLLAMA_BUILD_TOOLS=OFF \
        -DLLAMA_BUILD_TESTS=OFF \
        -DLLAMA_BUILD_SERVER=OFF \
        -DLLAMA_BUILD_MTMD=OFF \
        -DGGML_METAL=ON \
        -DGGML_METAL_EMBED_LIBRARY=ON \
        -DGGML_BLAS_DEFAULT=ON \
        -DGGML_NATIVE=OFF \
        -DGGML_OPENMP=OFF \
        -DLLAMA_OPENSSL=OFF \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$3" \
        -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO \
        -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY="" \
        -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
        -DCMAKE_C_FLAGS="$COMMON_FLAGS" \
        -DCMAKE_CXX_FLAGS="$COMMON_FLAGS" \
        $_extra \
        -S .
}

build_slice() {
    # $1 = slice name, $2 = sdk, $3 = min OS version
    _bdir="build-$1"
    case "$2" in
        iphoneos)        _rel=Release-iphoneos ;;
        iphonesimulator) _rel=Release-iphonesimulator ;;
        macosx)          _rel=Release ;;
    esac
    echo "=== Building slice $1 ($2, min $3) ==="
    configure "$_bdir" "$2" "$3"
    cmake --build "$_bdir" --config Release -j "$JOBS" -- -quiet
    _out="$REPO/Vendor/llama.xcframework/$1"
    mkdir -p "$_out"
    xcrun libtool -static -o "$_out/libllama-all.a" \
        "$_bdir/src/$_rel/libllama.a" \
        "$_bdir/ggml/src/$_rel/libggml.a" \
        "$_bdir/ggml/src/$_rel/libggml-base.a" \
        "$_bdir/ggml/src/$_rel/libggml-cpu.a" \
        "$_bdir/ggml/src/ggml-metal/$_rel/libggml-metal.a" \
        "$_bdir/ggml/src/ggml-blas/$_rel/libggml-blas.a"
    lipo -info "$_out/libllama-all.a"
}

rm -rf "$REPO/Vendor/llama.xcframework"
build_slice ios-arm64            iphoneos        "$IOS_MIN"
build_slice ios-arm64-simulator  iphonesimulator  "$IOS_MIN"
build_slice macos-arm64          macosx           "$MACOS_MIN"

echo "Done. Vendor/llama.xcframework now provides:"
find "$REPO/Vendor/llama.xcframework" -name "libllama-all.a" | sort
