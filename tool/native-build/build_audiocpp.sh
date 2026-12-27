#!/usr/bin/env bash
# Reproduces android/app/src/main/jniLibs/<abi>/libaudiocpp.so (stripped, 16 KB aligned)
# and copies the public C API header for VoiceAccept.
# Source: https://github.com/0xShug0/audio.cpp (PR #1886, tinyasr family)
#
# Only the `tinyasr` model family + the C API are compiled in (small footprint).
# Requirements: CMake 3.22 + Ninja, Android NDK 26.3, network access.
set -euo pipefail

NDK=${ANDROID_NDK_HOME:-/workspace/android-build/sdk/ndk/26.3.11579264}
CMAKE_BIN=${CMAKE_BIN:-/workspace/android-build/sdk/cmake/3.22.1/bin}
STRIP=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip

SRC=${1:-/workspace/tmp/audiocpp-src}     # checkout of 0xShug0/audio.cpp
BUILD_ROOT=${2:-/workspace/tmp}
HERE=$(cd "$(dirname "$0")/../.." && pwd)
OUT=$HERE/android/app/src/main/jniLibs

# armeabi-v7a needs one narrowing fix for 32-bit size_t (CLAP runtime is compiled
# into engine_core even when only tinyasr is enabled):
python3 - "$SRC/src/framework/conditioners/clap_audio_conditioner_runtime.cpp" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = 'runtime.options.graph_arena_bytes + (64ULL << 20), 131072}),'
new = 'static_cast<size_t>(runtime.options.graph_arena_bytes + (64ULL << 20)), 131072}),'
if old in s:
    open(p, 'w').write(s.replace(old, new))
PY

export PATH=$CMAKE_BIN:$PATH
build_abi() {
  local abi=$1
  local dir="$BUILD_ROOT/acpp-$abi"
  rm -rf "$dir"
  cmake -S "$SRC" -B "$dir" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI="$abi" -DANDROID_PLATFORM=android-24 \
    -DCMAKE_BUILD_TYPE=Release \
    -DAUDIOCPP_MODEL_SET=custom -DAUDIOCPP_MODELS=tinyasr \
    -DAUDIOCPP_BUILD_C_API=ON \
    -DENGINE_ENABLE_OPENMP=OFF -DGGML_OPENMP=OFF \
    -DENGINE_ENABLE_LLAMAFILE=OFF -DENGINE_ENABLE_NATIVE_CPU=OFF \
    -DENGINE_ENABLE_NEON=OFF \
    -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384"
  ninja -C "$dir" audiocpp -j3
  mkdir -p "$OUT/$abi" "$HERE/android/app/src/main/cpp/prebuilt/include"
  "$STRIP" --strip-unneeded -o "$OUT/$abi/libaudiocpp.so" "$dir/bin/libaudiocpp.so"
  cp "$SRC/include/audiocpp.h" "$HERE/android/app/src/main/cpp/prebuilt/include/audiocpp.h"
  ls -la "$OUT/$abi/libaudiocpp.so"
}

build_abi arm64-v8a
build_abi armeabi-v7a
