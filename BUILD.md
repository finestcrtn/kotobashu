# Building Kotobashu from source

## Prerequisites

- Flutter SDK (stable channel, 3.24+)
- Dart SDK (bundled with Flutter)
- Git

## Linux (Arch/CachyOS)

```bash
# 1. Clone
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app

# 2. Dependencies
flutter pub get

# 3. Build
flutter build linux --release

# 4. Bundle engines (Vulkan-enabled, one-time setup)
#    Option A: use your own build
cp -a ~/.local/share/kotoba-llama/whisper.cpp/build/bin \
      build/linux/x64/release/bundle/engines/whisper-bin
cp -a ~/.local/share/kotoba-llama/llama.cpp/build/bin \
      build/linux/x64/release/bundle/engines/llama-bin

#    Option B: download from Hugging Face (coming soon)

# 5. Run
./build/linux/x64/release/bundle/kotoba

# 6. (Optional) Create AppImage
# Requires: appimagetool + runtime-type2-x86_64
mkdir -p /tmp/Kotoba.AppDir/usr/bin
cp -a build/linux/x64/release/bundle/* /tmp/Kotoba.AppDir/usr/bin/
# ... (see scripts/build_appimage.sh)
```

## Windows

```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app
flutter pub get
flutter build windows --release
# Bundle engines (download from Hugging Face or build with Vulkan)
# Run: build/windows/x64/runner/Release/kotoba.exe
```

## macOS

```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app
flutter pub get
flutter build macos --release
# Bundle engines (Metal build)
# Run: build/macos/Build/Products/Release/kotobashu.app
```

## Tests

```bash
cd app
flutter test
```

## Engine provisioning

The app needs two native binaries per platform:
- `llama-server` (LLM inference, Vulkan/Metal)
- `whisper-cli` + `whisper-vad-speech-segments` (STT, Vulkan/Metal)

On a developer machine, build them from source:
```bash
# whisper.cpp
git clone https://github.com/ggerganov/whisper.cpp ~/.local/share/kotoba-llama/whisper.cpp
cd ~/.local/share/kotoba-llama/whisper.cpp
cmake -B build -DGGML_VULKAN=1
cmake --build build --config Release --target whisper-cli whisper-vad-speech-segments

# llama.cpp
git clone https://github.com/ggerganov/llama.cpp ~/.local/share/kotoba-llama/llama.cpp
cd ~/.local/share/kotoba-llama/llama.cpp
cmake -B build -DGGML_VULKAN=1
cmake --build build --config Release --target llama-server
```

The app finds them via adopted directories. For a shipped app, they are
bundled in the app directory (see `engines/` in the bundle).

## Notes

- Models are downloaded on first launch (~5.5 GB). No models are bundled.
- The app works offline after the first download.
- GPU is used when available (Vulkan on Linux/Windows, Metal on macOS).
  Falls back to CPU automatically.
