#!/usr/bin/env bash
# Build the native TinyASR shared library for desktop and Android.
#
# Usage:
#   bash scripts/build-tinyasr.sh --target linux-x64
#   bash scripts/build-tinyasr.sh --target android-arm64
#   bash scripts/build-tinyasr.sh --target all
#
# The upstream crate exposes a static library (libtinyasr.a) with C headers
# tinyasr.h and tinylid.h. A thin C shim links it with --whole-archive so
# dart:ffi can open one shared library with all 39 C symbols exported.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENGINE_DIR="$REPO_ROOT/engines/tinyasr"
BUILD_ROOT="$ENGINE_DIR/build"
SRC_DIR="$BUILD_ROOT/tinyasr-src"
SHIM="$ENGINE_DIR/native/kotoba_tinyasr.c"

TINYASR_COMMIT="c2e03f26442ab2e4b9e14c3919a85eede2f86d84"
TINYASR_REPO="https://github.com/dkaraush/tinyasr.git"
ANDROID_API=30

TARGET="${1:---target}"
if [[ "$TARGET" == "--target" ]]; then
  TARGET="${2:-linux-x64}"
fi

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: $1 is not installed or not on PATH. $2"
    exit 1
  fi
}

fetch_source() {
  if [[ -d "$SRC_DIR/.git" ]]; then
    local have
    have="$(git -C "$SRC_DIR" rev-parse HEAD 2>/dev/null || true)"
    if [[ "$have" == "$TINYASR_COMMIT" && -f "$SRC_DIR/src/lib.rs" ]]; then
      apply_patches
      mkdir -p "$ENGINE_DIR/include"
      cp "$SRC_DIR/include/tinyasr.h" "$SRC_DIR/include/tinylid.h" "$ENGINE_DIR/include/"
      return
    fi
    rm -rf "$SRC_DIR"
  fi
  mkdir -p "$BUILD_ROOT"
  echo "==> Fetching tinyasr @ ${TINYASR_COMMIT:0:12}"
  git init -q "$SRC_DIR"
  git -C "$SRC_DIR" remote add origin "$TINYASR_REPO"
  git -C "$SRC_DIR" fetch -q --depth 1 origin "$TINYASR_COMMIT"
  git -C "$SRC_DIR" checkout -q FETCH_HEAD
  git -C "$SRC_DIR" sparse-checkout set --no-cone src include Cargo.toml LICENSE README.md
  apply_patches
  mkdir -p "$ENGINE_DIR/include"
  cp "$SRC_DIR/include/tinyasr.h" "$SRC_DIR/include/tinylid.h" "$ENGINE_DIR/include/"
  cp "$SRC_DIR/LICENSE" "$ENGINE_DIR/LICENSE"
}

# Local patches on top of the pinned upstream commit.
# 0001 exposes tinylid_speech_ranges (Rust speech_ranges) so Kotoba can split
# an utterance at pauses and identify/decode each speech chunk separately.
apply_patches() {
  if grep -q 'tinylid_speech_ranges' "$SRC_DIR/src/lid/ffi.rs" 2>/dev/null; then
    return
  fi
  local patch
  for patch in "$ENGINE_DIR"/native/patches/*.patch; do
    [[ -f "$patch" ]] || continue
    # On Windows, core.autocrlf can check out patches with CRLF while the
    # upstream Rust sources use LF; strip CR so git apply matches cleanly.
    tr -d '\r' < "$patch" | git -C "$SRC_DIR" apply -
  done
}

ndk_clang() {
  local ndk="${ANDROID_NDK_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}/ndk/27.0.12077973}"
  if [[ ! -d "$ndk" ]]; then
    # Pick the newest installed NDK.
    local base
    base="$(dirname "$ndk")"
    ndk="$(ls -1d "$base"/* 2>/dev/null | sort -V | tail -1 || true)"
  fi
  local host_tag="linux-x86_64"
  if [[ "$(uname -s)" == "Darwin" ]]; then host_tag="darwin-x86_64"; fi
  echo "$ndk/toolchains/llvm/prebuilt/$host_tag/bin"
}

build_one() {
  local name="$1" rust_target="$2" flags="$3" abi="$4"
  echo "==> Building $name ($rust_target)"
  local rustflags=()
  if [[ -n "$flags" ]]; then
    read -r -a rustflags <<< "$flags"
  fi
  (cd "$SRC_DIR" && RUSTFLAGS="${rustflags[*]:-}" cargo build --release --features c-api --target "$rust_target")
  local static_lib="$SRC_DIR/target/$rust_target/release/libtinyasr.a"
  local out_dir="$ENGINE_DIR/$name"
  mkdir -p "$out_dir"
  local out="$out_dir/libkotoba_tinyasr.so"

  if [[ "$name" == linux-* ]]; then
    require_command gcc "Install a C compiler."
    gcc -shared -fPIC -O2 -o "$out" "$SHIM" \
      -I"$ENGINE_DIR/include" \
      -Wl,--whole-archive "$static_lib" -Wl,--no-whole-archive \
      -lpthread -ldl -lm
    strip --strip-unneeded "$out"
  elif [[ "$name" == macos-* ]]; then
    local out_dylib="$out_dir/libkotoba_tinyasr.dylib"
    local mac_arch="x86_64"
    [[ "$name" == macos-arm64 ]] && mac_arch="arm64"
    require_command cc "Install Xcode command line tools."
    # Without -arch, cc defaults to the host arch (x86_64 on Intel Macs) and
    # silently ignores every object in an arm64 static library, producing an
    # empty dylib with no symbols.
    cc -dynamiclib -arch "$mac_arch" -O2 -o "$out_dylib" "$SHIM" \
      -I"$ENGINE_DIR/include" \
      -Wl,-force_load,"$static_lib" \
      -lpthread -lm
    strip -x "$out_dylib" || true
    rm -f "$out"
    out="$out_dylib"
  elif [[ "$name" == windows-* ]]; then
    local out_dll="$out_dir/libkotoba_tinyasr.dll"
    local cc="x86_64-w64-mingw32-gcc"
    require_command "$cc" "Install MinGW-w64 (or build with MSVC) to link the Windows DLL."
    "$cc" -shared -O2 -s -o "$out_dll" "$SHIM" \
      -I"$ENGINE_DIR/include" \
      -Wl,--whole-archive "$static_lib" -Wl,--no-whole-archive \
      -lws2_32 -lbcrypt -luserenv -lntdll
    rm -f "$out"
    out="$out_dll"
  else
    local bin
    bin="$(ndk_clang)"
    local clang="$bin/${abi}${ANDROID_API}-clang"
    local strip_tool="$bin/llvm-strip"
    if [[ ! -x "$clang" ]]; then
      echo "ERROR: Android NDK clang not found at $clang (set ANDROID_NDK_HOME)."
      exit 1
    fi
    "$clang" -shared -fPIC -O2 -o "$out" "$SHIM" \
      -I"$ENGINE_DIR/include" \
      -Wl,--whole-archive "$static_lib" -Wl,--no-whole-archive \
      -ldl -lm
    "$strip_tool" --strip-unneeded "$out"
    # Flutter packages jniLibs from app/android/app/src/main/jniLibs/<abi>/.
    local jni_abi="$abi"
    case "$abi" in
      aarch64-linux-android) jni_abi="arm64-v8a" ;;
      armv7a-linux-androideabi) jni_abi="armeabi-v7a" ;;
      x86_64-linux-android) jni_abi="x86_64" ;;
    esac
    local jni_dir="$REPO_ROOT/app/android/app/src/main/jniLibs/$jni_abi"
    mkdir -p "$jni_dir"
    cp "$out" "$jni_dir/libkotoba_tinyasr.so"
  fi
  echo "    -> $out ($(du -h "$out" | cut -f1))"
}

require_command cargo "Install Rust stable with the Android targets via rustup."
require_command git "Install git."
fetch_source

case "$TARGET" in
  linux-x64)
    build_one linux-x64 x86_64-unknown-linux-gnu "" ""
    ;;
  android-arm64)
    build_one android-arm64 aarch64-linux-android "" aarch64-linux-android
    ;;
  android-armv7)
    # ARMv7 Android needs NEON explicitly (tinyasr's kernels use NEON asm).
    build_one android-armv7 armv7-linux-androideabi "-C target-feature=+neon" armv7a-linux-androideabi
    ;;
  android-x64)
    build_one android-x64 x86_64-linux-android "" x86_64-linux-android
    ;;
  macos-x64)
    build_one macos-x64 x86_64-apple-darwin "" ""
    ;;
  macos-arm64)
    build_one macos-arm64 aarch64-apple-darwin "" ""
    ;;
  windows-x64)
    build_one windows-x64 x86_64-pc-windows-gnu "" ""
    ;;
  all)
    build_one linux-x64 x86_64-unknown-linux-gnu "" ""
    build_one android-arm64 aarch64-linux-android "" aarch64-linux-android
    build_one android-armv7 armv7-linux-androideabi "-C target-feature=+neon" armv7a-linux-androideabi
    build_one android-x64 x86_64-linux-android "" x86_64-linux-android
    ;;
  *)
    echo "Unknown target: $TARGET"
    echo "Use: linux-x64 | android-arm64 | android-armv7 | android-x64 | all"
    exit 1
    ;;
esac
