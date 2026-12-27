#!/usr/bin/env bash
# Reproduces android/app/src/main/cpp/prebuilt/<abi>/libtinyasr.a for VoiceAccept.
# Source: https://github.com/dkaraush/tinyasr (GPL-3.0-or-later; see tinyasr-LICENSE.txt)
# API/model version 10. No external crate dependencies.
#
# Requirements: rustup (stable 1.101), Android NDK 26.3, network access.
set -euo pipefail

NDK=${ANDROID_NDK_HOME:-/workspace/android-build/sdk/ndk/26.3.11579264}
TOOLCHAIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
export RUSTUP_HOME=${RUSTUP_HOME:-/workspace/toolchains/rustup}
export CARGO_HOME=${CARGO_HOME:-/workspace/toolchains/cargo}
export PATH=$CARGO_HOME/bin:$PATH

SRC=${1:-/workspace/tmp/tinyasr-src}   # checkout of dkaraush/tinyasr @ main (src/, Cargo.toml, include/)
OUT=$(cd "$(dirname "$0")/../.." && pwd)/android/app/src/main/cpp/prebuilt

rustup target add aarch64-linux-android armv7-linux-androideabi

mkdir -p "$SRC/.cargo"
cat > "$SRC/.cargo/config.toml" <<EOF
[target.aarch64-linux-android]
linker = "$TOOLCHAIN/aarch64-linux-android24-clang"
ar = "$TOOLCHAIN/llvm-ar"

[target.armv7-linux-androideabi]
linker = "$TOOLCHAIN/armv7a-linux-androideabi24-clang"
ar = "$TOOLCHAIN/llvm-ar"
EOF

cd "$SRC"
CARGO_BUILD_JOBS=2 cargo build --release --target aarch64-linux-android --features c-api
# armeabi-v7a: Rust's armv7-linux-androideabi target has NEON off by default, while
# tinyasr's ARM kernels use NEON inline asm; every Android 7+ armeabi-v7a device
# supports NEON, so enable it explicitly.
CARGO_BUILD_JOBS=2 RUSTFLAGS="-C target-feature=+neon" \
  cargo build --release --target armv7-linux-androideabi --features c-api

mkdir -p "$OUT/arm64-v8a" "$OUT/armeabi-v7a" "$OUT/include"
cp target/aarch64-linux-android/release/libtinyasr.a "$OUT/arm64-v8a/libtinyasr.a"
cp target/armv7-linux-androideabi/release/libtinyasr.a "$OUT/armeabi-v7a/libtinyasr.a"
cp include/tinyasr.h "$OUT/include/tinyasr.h"
ls -la "$OUT"/*/libtinyasr.a
