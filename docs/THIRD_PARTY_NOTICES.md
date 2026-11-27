# Third-party notices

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
