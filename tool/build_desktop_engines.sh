#!/usr/bin/env bash
# Builds the VoiceAccept v2.0.1 desktop native engines for the host OS:
#   libvoicewhisper.so / voicewhisper.dll / libvoicewhisper.dylib   (whisper.cpp)
#   libvoicetinyasr.so / voicetinyasr.dll / libvoicetinyasr.dylib  (TinyASR Rust)
#   libvoiceaudiocpp.so / voiceaudiocpp.dll / libvoiceaudiocpp.dylib (audio.cpp)
#
# Usage:
#   bash tool/build_desktop_engines.sh
# Env:
#   VOICEACCEPT_ENGINES="whisper tinyasr audiocpp"  (default: all three)
#   VOICEACCEPT_ENGINE_OUT=<dir>   (default: build/desktop_engines)
#   VOICEACCEPT_ENGINE_WORK=<dir>  (default: build/desktop_engines_work)
#   CMAKE_BIN=cmake  JOBS=4
#   TINYASR_SRC=<checkout>  AUDIOCPP_SRC=<checkout>  (cloned if missing)
#
# Requirements: CMake 3.22+, a C/C++ compiler, git; Rust (cargo) for TinyASR.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${VOICEACCEPT_ENGINE_OUT:-"$ROOT/build/desktop_engines"}
WORK=${VOICEACCEPT_ENGINE_WORK:-"$ROOT/build/desktop_engines_work"}
ENGINES=${VOICEACCEPT_ENGINES:-"whisper tinyasr audiocpp"}
CMAKE=${CMAKE_BIN:-cmake}
JOBS=${JOBS:-4}
if [ -x "/workspace/toolchains/cargo/bin/cargo" ] && [ -z "${CARGO:-}" ]; then
  export CARGO_HOME=${CARGO_HOME:-/workspace/toolchains/cargo}
  export RUSTUP_HOME=${RUSTUP_HOME:-/workspace/toolchains/rustup}
  export PATH="$CARGO_HOME/bin:$PATH"
fi
CARGO=${CARGO:-cargo}

HOST_OS=$(uname -s | tr '[:upper:]' '[:lower:]')
case "$HOST_OS" in
  linux*) LIB_EXT="so"; LIB_PREFIX="lib" ;;
  darwin*) LIB_EXT="dylib"; LIB_PREFIX="lib" ;;
  *) LIB_EXT="so"; LIB_PREFIX="lib" ;;
esac

has_engine() {
  case " $ENGINES " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

mkdir -p "$OUT" "$WORK"

# copy_out <pattern> <required|optional>
# whisper + tinyasr are REQUIRED for the v2.0.1 release (their absence in the
# v2.0.0 Windows ZIP was a silent bug); audio.cpp stays optional.
copy_out() {
  local pattern="$1"
  local required="${2:-required}"
  local found
  found=$(find "$WORK" -maxdepth 4 -name "$pattern" -type f | head -n 1 || true)
  if [ -z "$found" ]; then
    if [ "$required" = "optional" ]; then
      echo "WARN: optional artifact $pattern not found" >&2
      return 0
    fi
    echo "ERROR: required artifact $pattern was not built" >&2
    exit 1
  fi
  cp -f "$found" "$OUT/"
  echo "  -> $OUT/$(basename "$found")"
}

# ---------------------------------------------------------------------------
# 1) whisper.cpp desktop C ABI (vendored v1.9.6, no network needed)
# ---------------------------------------------------------------------------
if has_engine whisper; then
  echo "== Building voicewhisper (whisper.cpp)"
  "$CMAKE" -S "$ROOT/desktop/native" -B "$WORK/whisper" \
    -DCMAKE_BUILD_TYPE=Release \
    -DVOICEACCEPT_BUILD_WHISPER=ON
  "$CMAKE" --build "$WORK/whisper" --target voicewhisper -j "$JOBS"
  copy_out "${LIB_PREFIX}voicewhisper.${LIB_EXT}" required
fi

# ---------------------------------------------------------------------------
# 2) TinyASR (Rust, dkaraush/tinyasr, C API)
# ---------------------------------------------------------------------------
if has_engine tinyasr; then
  echo "== Building voicetinyasr (TinyASR Rust)"
  SRC=${TINYASR_SRC:-"$WORK/tinyasr-src"}
  if [ ! -f "$SRC/Cargo.toml" ]; then
    git clone --depth 1 https://github.com/dkaraush/tinyasr.git "$SRC"
  fi
  BUILD_SRC="$WORK/tinyasr-build-src"
  rm -rf "$BUILD_SRC"
  mkdir -p "$BUILD_SRC"
  cp -r "$SRC/src" "$SRC/include" "$SRC/Cargo.toml" "$SRC/Cargo.lock" "$BUILD_SRC/" 2>/dev/null || cp -r "$SRC/src" "$SRC/include" "$SRC/Cargo.toml" "$BUILD_SRC/"
  # Cargo declares crate-type = ["cdylib"]; add staticlib so our C ABI wrapper
  # can link against libtinyasr.a into ONE shared library.
  python3 - "$BUILD_SRC/Cargo.toml" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
if 'staticlib' not in s:
    s = s.replace('crate-type = ["cdylib"]', 'crate-type = ["cdylib", "staticlib"]')
    open(p, 'w', encoding='utf-8').write(s)
PY
  (cd "$BUILD_SRC" && CARGO_BUILD_JOBS="$JOBS" RUSTFLAGS="${RUSTFLAGS:--C target-cpu=x86-64}" "$CARGO" build --release --features c-api)
  STATIC_LIB="$BUILD_SRC/target/release/libtinyasr.a"
  if [ ! -f "$STATIC_LIB" ]; then
    echo "ERROR: libtinyasr.a was not produced by cargo" >&2
    exit 1
  fi
  "$CMAKE" -S "$ROOT/desktop/native" -B "$WORK/tinyasr" \
    -DCMAKE_BUILD_TYPE=Release \
    -DTINYASR_STATIC_LIB="$STATIC_LIB" \
    -DTINYASR_INCLUDE_DIR="$BUILD_SRC/include"
  "$CMAKE" --build "$WORK/tinyasr" --target voicetinyasr -j "$JOBS"
  copy_out "${LIB_PREFIX}voicetinyasr.${LIB_EXT}" required
fi

# ---------------------------------------------------------------------------
# 3) audio.cpp C API (0xShug0/audio.cpp, tinyasr family only)
# ---------------------------------------------------------------------------
if has_engine audiocpp; then
  echo "== Building voiceaudiocpp (audio.cpp)"
  SRC=${AUDIOCPP_SRC:-"$WORK/audiocpp-src"}
  if [ ! -f "$SRC/CMakeLists.txt" ]; then
    git clone --depth 1 --recursive https://github.com/0xShug0/audio.cpp.git "$SRC"
  fi
  CORE_BUILD="$WORK/audiocpp-core"
  "$CMAKE" -S "$SRC" -B "$CORE_BUILD" \
    -DCMAKE_BUILD_TYPE=Release \
    -DAUDIOCPP_MODEL_SET=custom -DAUDIOCPP_MODELS=tinyasr \
    -DAUDIOCPP_BUILD_C_API=ON \
    -DENGINE_ENABLE_OPENMP=OFF -DGGML_OPENMP=OFF \
    -DENGINE_ENABLE_LLAMAFILE=OFF -DENGINE_ENABLE_NATIVE_CPU=OFF \
    -DENGINE_ENABLE_NEON=OFF
  "$CMAKE" --build "$CORE_BUILD" --target audiocpp -j "$JOBS"
  AUDIO_LIB=$(find "$CORE_BUILD" -name "${LIB_PREFIX}audiocpp.${LIB_EXT}" -type f | head -n 1 || true)
  if [ -z "$AUDIO_LIB" ]; then
    echo "WARN: libaudiocpp not found after build; skipping voiceaudiocpp" >&2
  else
    cp -f "$AUDIO_LIB" "$OUT/" || true
    "$CMAKE" -S "$ROOT/desktop/native" -B "$WORK/audiocpp" \
      -DCMAKE_BUILD_TYPE=Release \
      -DAUDIOCPP_LIB="$AUDIO_LIB" \
      -DAUDIOCPP_INCLUDE_DIR="$SRC/include"
    "$CMAKE" --build "$WORK/audiocpp" --target voiceaudiocpp -j "$JOBS"
    copy_out "${LIB_PREFIX}voiceaudiocpp.${LIB_EXT}" optional
  fi
fi

echo "== Desktop engine outputs in $OUT:"
ls -la "$OUT"
