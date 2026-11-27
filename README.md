# Kotobashu

<p align="center">
  <img src="docs/assets/kotobashu-github.svg" alt="Kotobashu" width="200" height="80">
</p>

A Japanese/English language-learning app with local AI. Runs entirely on your
machine — no cloud, no subscriptions, no data leaves your computer.

**Platforms:** Linux (AppImage), Windows, macOS

## Download

Pre-built releases are available on the
[Releases page](https://github.com/finestcrtn/kotobashu/releases).

| Platform | File |
|---|---|
| Linux | `Kotobashu-x86_64.AppImage` |
| Windows | `Kotobashu-windows-x64.zip` |
| macOS | `Kotobashu-macos.dmg` |

### First launch

On first launch the app downloads the models it needs (~5.5 GB). This
happens once. After that it works fully offline.

**Linux (AppImage):**
```bash
chmod +x Kotobashu-x86_64.AppImage
./Kotobashu-x86_64.AppImage
```

**Windows:** Extract the zip, run `kotoba.exe`.

**macOS:** Open the DMG, double-click "Install Kotobashu.command". It copies
the app to `/Applications`, clears the quarantine flag, and launches it.
Alternatively, drag `Kotobashu.app` to Applications and right-click → Open.

## Building from source

See [BUILD.md](BUILD.md) and [ENGINES.md](ENGINES.md) for per-platform instructions.
Use the scripts in `scripts/` for the one-command build flow.

### Quick start (Linux)

```bash
git clone https://github.com/finestcrtn/kotobashu.git
cd kotobashu/app
flutter pub get
flutter build linux --release

# Bundle engines (Vulkan-enabled, build from source or download prebuilt)
mkdir -p build/linux/x64/release/bundle/engines
cp -a /path/to/whisper-bin build/linux/x64/release/bundle/engines/whisper-bin
cp -a /path/to/llama-bin build/linux/x64/release/bundle/engines/llama-bin

# Run
./build/linux/x64/release/bundle/kotoba
```

## Engine provisioning

The app needs two native binaries per platform:

- `llama-server` — LLM inference (Vulkan on Linux/Windows, Metal on macOS)
- `whisper-cli` + `whisper-vad-speech-segments` — speech recognition (Vulkan on Linux/Windows, Metal on macOS)

On a developer machine, build them from source. The app finds them via adopted
directories (`~/.local/share/kotoba-llama/`). For a shipped app, they are
bundled in the app directory.

See BUILD.md for build commands.

## Models

Models are downloaded on first launch from Hugging Face:
- **LLM**: Gemma 4 E2B (default, 5.23 GB) or LFM 2.5 1.2B (1.07 GB)
- **TTS**: Supertonic 3 (145 MB, 7 files)
- **STT**: Whisper small (191 MB, 2 files)

Total: ~5.57 GB for the default selection.

Models are stored in:
- Linux: `~/.local/share/com.kotoba.kotoba/models/`
- Windows: `%LOCALAPPDATA%\com.kotoba.kotoba\models\`
- macOS: `~/Library/Application Support/com.kotoba.kotoba/models/`

## Features

- **Local AI chat** — LLM runs on your machine, fully offline
- **Voice** — TTS speaks replies aloud (Supertonic, local)
- **Dictation** — STT turns speech into text (Whisper, local)
- **Spaced repetition** — SRS cards for vocabulary review
- **Mistakes bank** — tracks and reviews common errors
- **Multi-language** — English↔Japanese, Russian↔English and English→German ship built in. Custom pairs can be made in-app from the 31 languages all three local engines support; see [docs/ADDING_A_LANGUAGE_PAIR.md](docs/ADDING_A_LANGUAGE_PAIR.md).
- **GPU acceleration** — Vulkan (Linux/Windows), Metal (macOS). Falls back to CPU.

## Development

### Building from source
See [BUILD.md](BUILD.md).

### Tests
```bash
cd app
flutter test
```

### Debug logging
The app writes debug logs to:
- Linux/macOS: `/tmp/kotoba-debug/console.log`
- Windows: `%TEMP%\kotoba-debug\console.log`

### Force download (developer)
To force re-download all models (even if present):
```bash
KOTOBA_FORCE_DOWNLOAD=1 ./kotoba
```

### Reset everything
Settings → "Reset everything" clears all chats, mistakes, and review cards,
returns to first-launch setup. Downloaded models are kept.

## License

See individual model licenses. The app code is proprietary.
