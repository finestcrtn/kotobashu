#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$REPO_ROOT/app"
ENGINE_RELEASE="kotobashu-engines-v1"
ENGINE_ASSET="kotobashu-engines-linux-x64.tar.gz"
ENGINE_SHA256="1109BFE50E548BB3A67C633E50CC48B40A578C0561FBDF69600187E756612F9F"
ENGINE_URL="https://github.com/finestcrtn/kotobashu/releases/download/$ENGINE_RELEASE/$ENGINE_ASSET"
ENGINE_DIR="$APP_DIR/build/linux/x64/release/bundle/engines"
TEMP_DIR="/tmp/kotobashu-build"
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
require_command tar "Install tar."
require_command sha256sum "Install coreutils."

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
actual="$(sha256sum "$ARCHIVE" | awk '{print $1}' | tr '[:lower:]' '[:upper:]')"
if [[ "$actual" != "$ENGINE_SHA256" ]]; then
  echo "ERROR: engine archive checksum mismatch."
  echo "Expected: $ENGINE_SHA256"
  echo "Actual:   $actual"
  exit 1
fi

echo "==> Building application"
cd "$APP_DIR"
flutter pub get
flutter build linux --release

if [[ ! -f "$APP_DIR/build/linux/x64/release/bundle/kotoba" ]]; then
  echo "ERROR: build finished but kotoba was not produced."
  exit 1
fi

echo "==> Building desktop STT LID library (same whisper.cpp as Android)"
mkdir -p "$TEMP_DIR/wfbuild"
cmake -S "$REPO_ROOT/app/plugins/whisper_cpp_flutter_plus" -B "$TEMP_DIR/wfbuild" -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON >/dev/null 2>&1
cmake --build "$TEMP_DIR/wfbuild" -j"$(nproc)" >/dev/null 2>&1
mkdir -p "$APP_DIR/build/linux/x64/release/bundle/lib"
cp "$TEMP_DIR/wfbuild/libwhisper_flutter.so" "$APP_DIR/build/linux/x64/release/bundle/lib/"
chmod +x "$APP_DIR/build/linux/x64/release/bundle/lib/libwhisper_flutter.so"
chmod +x "$APP_DIR/build/linux/x64/release/bundle/lib/libwhisper_flutter.so"

echo "==> Staging engines"
mkdir -p "$APP_DIR/build/linux/x64/release/bundle"
rm -rf "$ENGINE_DIR"
mkdir -p "$ENGINE_DIR"
tar -xzf "$ARCHIVE" -C "$APP_DIR/build/linux/x64/release/bundle" || tar_status=$?
if [[ "${tar_status:-0}" -gt 1 ]]; then exit "$tar_status"; fi
chmod +x \
  "$ENGINE_DIR/llama-bin/llama-server" \
  "$ENGINE_DIR/whisper-bin/whisper-cli" \
  "$ENGINE_DIR/whisper-bin/whisper-vad-speech-segments"

for required in "engines/llama-bin/llama-server" "engines/whisper-bin/whisper-cli" "engines/whisper-bin/whisper-vad-speech-segments"; do
  if [[ ! -f "$APP_DIR/build/linux/x64/release/bundle/$required" ]]; then
    echo "ERROR: missing $required"
    exit 1
  fi
done


echo "Build complete: $APP_DIR/build/linux/x64/release/bundle/kotoba"
