# Engine management

Kotobashu needs two native engines per platform:

- `llama-server` for local LLM inference
- `libkotoba_tinyasr.so` / `.dylib` / `.dll` (TinyASR + tinylid + built-in Silero VAD) for speech recognition

Model weights are still downloaded on first app launch. Engines are not.

## Preserved engine bundles

Working engines are stored as separate, versioned GitHub Release assets, not in
Git and not rebuilt by ordinary app releases. The app release workflow downloads
the pinned bundle for each platform and verifies its SHA-256 before packaging.

Current bundle: `kotobashu-engines-v1`

| Platform | Asset | Status |
|---|---|---|
| Windows x64 | `kotobashu-engines-windows-x64.zip` | Available |
| Linux x64 | `kotobashu-engines-linux-x64.tar.gz` | Available |
| macOS x64 | `kotobashu-engines-macos-x64.zip` | Available (Intel only) |
| macOS arm64 | `kotobashu-engines-macos-arm64.zip` | Available (Apple Silicon, native) |

The lock file is `engines/engines.lock.json`.

## Source builds

Run one script for your platform after checking out the repository:

- Windows: `powershell -File scripts/build-windows.ps1`
- Linux: `bash scripts/build-linux.sh`
- macOS x64: `bash scripts/build-macos.sh` (Intel; picks the x64 engine bundle automatically)
- macOS arm64: `bash scripts/build-macos.sh` on Apple Silicon (picks the arm64 engine bundle automatically)

The two macOS engine bundles are architecture-specific. Use the one matching
your Mac; the Flutter app binary itself is universal and needs no separate build.

Each script checks for required tools, downloads and verifies the pinned engine
bundle, stages it beside the app, builds the release app, and verifies that the
required engine executables are present.

## Engine updates

Engine updates are deliberate maintenance work. They are never performed by an
ordinary application commit or release. To update an engine:

1. Build and test the new engine.
2. Create a platform archive with the normalized `engines/` layout.
3. Record its SHA-256 and provenance.
4. Upload it as a new engine-bundle release or asset.
5. Update `engines/engines.lock.json`.
6. Test source builds and app releases before changing the pinned bundle.