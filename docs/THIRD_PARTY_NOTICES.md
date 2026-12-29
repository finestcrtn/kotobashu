# Third-party notices

## TinyASR speech recognition (`tinyasr`, `tinylid`, `.tzf` packs)

On-device speech recognition uses **TinyASR** and its Spoken Language ID
component **tinylid**, linked as a native shared library (`libkotoba_tinyasr.so`).

- Source: https://github.com/dkaraush/tinyasr (pinned commit in `engines/tinyasr/engines.lock.json`)
- Models: https://huggingface.co/TelegramMessenger/TinyASR
- Licence: **Apache License 2.0** (library and all model files)
- Training corpus: primarily YODAS v3 (ESPnet), **CC BY 3.0**
- Voice activity detection: Silero VAD (`silero_vad.onnx`), **MIT**

The app ships one small modification to the pinned upstream C API:
`tinylid_speech_ranges` exposes the Rust `speech_ranges` function so an
utterance can be split at pauses into per-language chunks (patch in
`engines/tinyasr/native/patches/`).

## fastText language identification (`lid.176.ftz`)

The app bundles `assets/lid.176.ftz`, the compact quantized fastText language
identification model published by Facebook AI Research.

- Model: `lid.176.ftz` (176 languages, ~916 KB)
- Source: https://fasttext.cc/docs/en/language-identification.html
- Licence: **Creative Commons Attribution-ShareAlike 3.0** (CC BY-SA 3.0)
- Authors: Facebook AI Research (fastText team)

The model is used on-device to label each split TTS chunk with the ISO-639-1
code of its language, restricted to the two languages of the active pair.

## `lang_id` (pure-Dart fastText inference)

- Package: https://pub.dev/packages/lang_id
- Licence: MIT
- Version used: 0.3.0

`lang_id` reads the model and computes predictions in pure Dart; no native
library or FFI is used for language detection.

## edge-tts (Sec-MS-GEC token algorithm)

`lib/src/core/speech/edge_tts_drm.dart` is a dependency-free Dart port of the
obfuscated `Sec-MS-GEC` token generator in `rany2/edge-tts`
(`src/edge_tts/drm.py`). The public client token and the handshake format come
from the same project.

- Project: https://github.com/rany2/edge-tts
- Licence: **MIT**
- Used by the optional online voice provider (`docs/ONLINE_TTS.md`).

No code from the project is bundled as a package; the algorithm was translated
so the app needs no extra dependency for the handshake.


## media_kit (local video playback)

- Package: https://pub.dev/packages/media_kit
- Video rendering: https://pub.dev/packages/media_kit_video
- Native video libraries: https://pub.dev/packages/media_kit_libs_video
- Licence: **MIT** (libmpv and its bundled codecs keep their own licences).

Used for local-video TextTutor sessions: track enumeration/selection (audio,
subtitles), playback and subtitle rendering. In-app attribution for libmpv is
provided by the package.

## FFmpeg Kit (`ffmpeg_kit_flutter_new_min`)

- Package: https://pub.dev/packages/ffmpeg_kit_flutter_new_min
- Upstream: https://github.com/sk3llo/ffmpeg_kit_flutter
- Licence: **LGPL-3.0** (this variant contains no GPL codecs); FFmpeg and each
  bundled library keep their own licences.

Used only to convert embedded subtitle tracks and user-supplied subtitle files
into plain SRT for TextTutor chunks. Windows/Linux builds install the bundle's
`LICENSES/` notices next to the executable; other platforms carry them inside
the plugin's platform bundle.
