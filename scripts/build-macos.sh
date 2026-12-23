#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$REPO_ROOT/app"
ENGINE_RELEASE="kotobashu-engines-v1"
HOST_ARCH="$(uname -m)"
if [[ "$HOST_ARCH" == "arm64" || "$HOST_ARCH" == "aarch64" ]]; then
  ENGINE_ASSET="kotobashu-engines-macos-arm64.zip"
  ENGINE_SHA256="936774F01E9F3B27A3C94B09BB3EB2F4937C396BBC75EAB27D9EF1354E5DC717"
else
  ENGINE_ASSET="kotobashu-engines-macos-x64.zip"
  ENGINE_SHA256="309BD61978815C5A40923CC2B02ED12483F5CB91028BC1C9E9DB1521C05F5F06"
fi
ENGINE_URL="https://github.com/finestcrtn/kotobashu/releases/download/$ENGINE_RELEASE/$ENGINE_ASSET"
ENGINE_DIR="$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS/engines"
TEMP_DIR="${TMPDIR:-/tmp}/kotobashu-build"
ARCHIVE="$TEMP_DIR/$ENGINE_ASSET"

mkdir -p "$TEMP_DIR"

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: $1 is not installed or not on PATH."
    echo "$2"
    exit 1
  fi
}

require_command flutter "Install Flutter stable (3.47+) and add flutter/bin to PATH."
require_command unzip "Install unzip."
require_command shasum "Install shasum (comes with macOS)."

if [[ ! -f "$ARCHIVE" ]]; then
  echo "==> Fetching pinned engine bundle"
  if command -v gh >/dev/null 2>&1; then
    gh release download "$ENGINE_RELEASE" -R finestcrtn/kotobashu -p "$ENGINE_ASSET" -O "$ARCHIVE"
  elif command -v python3 >/dev/null 2>&1; then
    python3 - "$ENGINE_RELEASE" "$ENGINE_ASSET" "$ARCHIVE" "${GITHUB_TOKEN:-}" <<'PY'
import json, os, sys, urllib.request
release, asset_name, out, token = sys.argv[1:]
headers = {"User-Agent": "kotobashu-build", "Accept": "application/vnd.github+json"}
if token:
    headers["Authorization"] = "Bearer " + token
req = urllib.request.Request(f"https://api.github.com/repos/finestcrtn/kotobashu/releases/tags/{release}", headers=headers)
with urllib.request.urlopen(req) as r:
    data = json.load(r)
asset = next((a for a in data["assets"] if a["name"] == asset_name), None)
if asset is None:
    raise SystemExit(f"Engine asset {asset_name} was not found in release {release}.")
headers["Accept"] = "application/octet-stream"
req = urllib.request.Request(asset["url"], headers=headers)
with urllib.request.urlopen(req) as r, open(out, "wb") as f:
    while True:
        chunk = r.read(1024 * 1024)
        if not chunk:
            break
        f.write(chunk)
PY
  else
    echo "ERROR: install either gh or python3 to download the engine bundle."
    exit 1
  fi
fi

echo "==> Verifying engine bundle"
actual="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}' | tr '[:lower:]' '[:upper:]')"
if [[ "$actual" != "$ENGINE_SHA256" ]]; then
  echo "ERROR: engine archive checksum mismatch."
  echo "Expected: $ENGINE_SHA256"
  echo "Actual:   $actual"
  exit 1
fi

echo "==> Building desktop STT LID library (same whisper.cpp as Android)"
mkdir -p "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS/lib"
cmake -S "$REPO_ROOT/app/plugins/whisper_cpp_flutter_plus" -B "$TEMP_DIR/wfbuild" -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON >/dev/null 2>&1
cmake --build "$TEMP_DIR/wfbuild" -j"$(nproc)" >/dev/null 2>&1
cp "$TEMP_DIR/wfbuild/libwhisper_flutter.dylib" "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS/lib/" 2>/dev/null || \\
  cp "$TEMP_DIR/wfbuild/libwhisper_flutter.so" "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS/lib/libwhisper_flutter.dylib" 2>/dev/null || true
chmod +x "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS/lib/"* 2>/dev/null || true

echo "==> Staging engines"
mkdir -p "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS"
rm -rf "$ENGINE_DIR"
mkdir -p "$ENGINE_DIR"
unzip -q "$ARCHIVE" -d "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS"

for required in "engines/llama-bin/llama-server" "engines/whisper-bin/whisper-cli" "engines/whisper-bin/whisper-vad-speech-segments"; do
  if [[ ! -f "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS/$required" ]]; then
    echo "ERROR: missing $required"
    exit 1
  fi
done

echo "==> Building application"
cd "$APP_DIR"
flutter pub get
flutter build macos --release

if [[ ! -f "$APP_DIR/build/macos/Build/Products/Release/kotoba.app/Contents/MacOS/kotoba" ]]; then
  echo "ERROR: build finished but kotoba was not produced."
  exit 1
fi

# Xcode signed the bundle BEFORE the engines/helpers were staged into it.
# Any file added or re-signed afterwards invalidates the outer signature, and
# a downloaded copy then triggers Gatekeeper's "app is damaged" rejection.
# Re-sign nested code, then the app itself with its real entitlements.
APP_BUNDLE="$APP_DIR/build/macos/Build/Products/Release/kotoba.app"
echo "==> Re-signing app bundle"
codesign --force --deep --sign - --timestamp=none "$APP_BUNDLE"
codesign --force --sign - --timestamp=none \
  --entitlements "$APP_DIR/macos/Runner/Release.entitlements" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "Build complete: $APP_BUNDLE"
echo "NOTE: engines are $HOST_ARCH ($ENGINE_ASSET). Use the matching release DMG for your Mac: Kotobashu-macos-x64.dmg (Intel) or Kotobashu-macos-arm64.dmg (Apple Silicon)."