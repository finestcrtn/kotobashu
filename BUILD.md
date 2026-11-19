# Building Kotobashu from source

Engine binaries are provided as pinned GitHub Release assets. Use the
platform build scripts in `scripts/` instead of building llama.cpp or
whisper.cpp manually:

- Windows: `powershell -File scripts/build-windows.ps1`
- Linux: `bash scripts/build-linux.sh`
- macOS: pending the macOS engine upload (see ENGINES.md)

## Prerequisites (all platforms)

- Flutter SDK (stable channel, 3.24+)
- Dart SDK (bundled with Flutter)
- Git
- CMake 3.16+

## Linux (Arch/CachyOS)

### 1. Clone
```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app
```

### 2. Dependencies
```bash
flutter pub get
```

### 3. Build engines (Vulkan)
```bash
# whisper.cpp
git clone https://github.com/ggerganov/whisper.cpp /tmp/whisper.cpp
cd /tmp/whisper.cpp && git checkout 339f2b4e27d7c3b52f44a124a854abba507acff3
cmake -B build -DGGML_VULKAN=1 -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --target whisper-cli whisper-vad-speech-segments

# llama.cpp
git clone https://github.com/ggerganov/llama.cpp /tmp/llama.cpp
cd /tmp/llama.cpp && git checkout d59d455fd8ea09e5a2e87ce2a9d668267ffb5ccd
cmake -B build -DGGML_VULKAN=1 -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --target llama-server
```

### 4. Build app
```bash
cd kotobashu/app
flutter build linux --release
```

### 5. Bundle engines
```bash
mkdir -p build/linux/x64/release/bundle/engines
cp -a /tmp/whisper.cpp/build/bin build/linux/x64/release/bundle/engines/whisper-bin
cp -a /tmp/llama.cpp/build/bin build/linux/x64/release/bundle/engines/llama-bin
```

### 6. Run
```bash
./build/linux/x64/release/bundle/kotoba
```

### 7. (Optional) Create AppImage
```bash
# Requires: appimagetool + runtime-type2-x86_64
# See scripts/build_appimage.sh
```

## Windows

### 1. Clone
```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app
```

### 2. Dependencies
```bash
flutter pub get
```

### 3. Build engines (Vulkan)
```powershell
# Requires: Vulkan SDK, CMake, Visual Studio
git clone https://github.com/ggerganov/whisper.cpp C:\whisper.cpp
cd C:\whisper.cpp; git checkout 339f2b4e27d7c3b52f44a124a854abba507acff3
cmake -B build -DGGML_VULKAN=1 -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --target whisper-cli whisper-vad-speech-segments

git clone https://github.com/ggerganov/llama.cpp C:\llama.cpp
cd C:\llama.cpp; git checkout d59d455fd8ea09e5a2e87ce2a9d668267ffb5ccd
cmake -B build -DGGML_VULKAN=1 -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --target llama-server
```

### 4. Build app
```bash
flutter build windows --release
```

### 5. Bundle engines
```powershell
New-Item -ItemType Directory -Force -Path build/windows/x64/runner/Release/engines/whisper-bin
New-Item -ItemType Directory -Force -Path build/windows/x64/runner/Release/engines/llama-bin
Copy-Item -Recurse C:\whisper.cpp\build\bin\* build/windows/x64/runner/Release/engines/whisper-bin/
Copy-Item -Recurse C:\llama.cpp\build\bin\* build/windows/x64/runner/Release/engines/llama-bin/
```

### 6. Run
```bash
build\windows\x64\runner\Release\kotoba.exe
```

## macOS (universal: Intel + Apple Silicon)

### 1. Clone
```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app
```

### 2. Dependencies
```bash
flutter pub get
```

### 3. Build engines (Metal, universal)
```bash
# whisper.cpp
git clone https://github.com/ggerganov/whisper.cpp /tmp/whisper.cpp
cd /tmp/whisper.cpp && git checkout 339f2b4e27d7c3b52f44a124a854abba507acff3
cmake -B build -DGGML_METAL=1 -DCMAKE_OSX_ARCHITECTURES="x86_64;arm64" -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --target whisper-cli whisper-vad-speech-segments

# llama.cpp
git clone https://github.com/ggerganov/llama.cpp /tmp/llama.cpp
cd /tmp/llama.cpp && git checkout d59d455fd8ea09e5a2e87ce2a9d668267ffb5ccd
cmake -B build -DGGML_METAL=1 -DCMAKE_OSX_ARCHITECTURES="x86_64;arm64" -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release --target llama-server
```

### 4. Build app
```bash
flutter build macos --release
```

### 5. Bundle engines
```bash
mkdir -p build/macos/Build/Products/Release/Kotobashu.app/Contents/MacOS/engines
cp -a /tmp/whisper.cpp/build/bin \
      build/macos/Build/Products/Release/Kotobashu.app/Contents/MacOS/engines/whisper-bin
cp -a /tmp/llama.cpp/build/bin \
      build/macos/Build/Products/Release/Kotobashu.app/Contents/MacOS/engines/llama-bin
```

### 6. Run
```bash
open build/macos/Build/Products/Release/Kotobashu.app
```

## Tests

```bash
cd app
flutter test
```

## Releases (GitHub CLI)

`gh` is installed and authenticated on this machine (see the user-level
`AGENTS.md` in `~/.config/opencode/` for the exact path and auth details).
The release workflow is manual only — pushes never build:

```bash
gh workflow run build.yml -R finestcrtn/kotobashu \
  -f version=v0.3.0 -f publish=true
gh run list -R finestcrtn/kotobashu --workflow build.yml
gh release view v0.3.0 -R finestcrtn/kotobashu
```

If Actions runners are unavailable (e.g. account billing block), build the
Windows release locally with the same steps as the workflow:

```powershell
cd app; flutter build windows --release
# fetch + verify the pinned engine bundle, then:
powershell -File scripts/package-windows-release.ps1 `
  -ReleaseDir "app/build/windows/x64/runner/Release" `
  -OutputZip "app/build/windows/Kotobashu-windows-x64.zip"
# upload to a draft release:
gh release create v0.3.0 -R finestcrtn/kotobashu --draft --generate-notes `
  --title "Kotobashu v0.3.0"
gh release upload v0.3.0 app/build/windows/Kotobashu-windows-x64.zip `
  -R finestcrtn/kotobashu --clobber
```

Engine bundle pin and download logic: `scripts/fetch-engine.py` and the
`Download engines (Windows)` step in `.github/workflows/build.yml`.

## Engine provisioning

The app needs two native binaries per platform:
- `llama-server` (LLM inference, Vulkan/Metal)
- `whisper-cli` + `whisper-vad-speech-segments` (STT, Vulkan/Metal)

On a developer machine, build them from source (see above). The app finds
them via adopted directories. For a shipped app, they are bundled in the
app directory (see `engines/` in the bundle).

## Notes

- Models are downloaded on first launch (~5.5 GB). No models are bundled.
- The app works offline after the first download.
- GPU is used when available (Vulkan on Linux/Windows, Metal on macOS).
  Falls back to CPU automatically.
- Code signing is optional for testing. Required for distribution
  (SmartScreen on Windows, Gatekeeper on macOS).
- Intel Macs: Metal works with discrete GPU (AMD Radeon). Integrated-only
  Intel Macs fall back to CPU. Universal binary works on both Intel and
  Apple Silicon.
