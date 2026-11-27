# Optional online voice (Microsoft Edge neural TTS)

Kotobashu normally speaks replies with the bundled Supertonic 3 model. Settings →
**Online voice** switches speech to Microsoft Edge's neural service. It is off by
default: an install without a network connection keeps working exactly as before.

## Why this works now

Edge's service accepts only **one `<voice>` element per SSML request**.
Kotobashu already splits every reply into single-language chunks (`TtsSegmenter`)
and labels each one against the active pair (`TtsLanguageLabeler`, restricted to
that pair's two codes). The online provider groups consecutive chunks with the
same label and sends one request per group. Every group uses the **same
multilingual persona**, so an English sentence followed by a French one sounds
like one person rather than two different speakers. No third language can leak
in, because the labeler only ever chooses between the active pair's codes.

Microsoft rejects SSML containing more than one voice, so the "one combined
multi-voice script" idea is deliberately **not** used. The persona reads each
language naturally on its own; grouping keeps every request single-language and
gives the voice a clean language signal.

### The persona

`kEdgePersona` in `edge_tts_client.dart` is `en-US-EmmaMultilingualNeural`
(female, friendly, suited to education). The other three voices Microsoft
documents for the same 77 languages / 91 locales are kept in `kEdgePersonas`
as one-line alternatives: `en-US-AvaMultilingualNeural` (female),
`en-US-BrianMultilingualNeural` (male), `en-US-AndrewMultilingualNeural` (male).
All four cover the app's 31 codes. Changing the constant switches the whole
online voice consistently — there is no per-language voice lookup, because
locale-specific Edge voices are different speakers, and no two personas in the
catalog have versions across our languages.

## What is reused

Nothing about playback changes. Each group's MP3 is filed as a segment in the
same ordered queue as offline synthesis, so these keep working identically:

- sequential, submission-order playback;
- the "Thinking" → "Speaking" state machine and karaoke text reveal;
- replay of the last reply (files are cached, no second network request);
- stop / new-chat interruption;
- per-pair language labels, including custom pairs.

The online provider needs no downloaded TTS models. It works on a fresh install
as soon as the user enables it. Generated audio is cached for replay; only new
replies need a connection.

## Behaviour and limits

- The user's speed setting becomes an SSML `prosody rate`. The CJK slowdown
  constant is not applied — the multilingual voice reads each language on its
  own terms.
- The documented `<lang xml:lang>` element is rejected by Edge's endpoint, so a
  single combined script with language switches is impossible. Each group is a
  separate request with the same persona.
- One language group is capped at ~3.6 KB of UTF-8 text; longer replies are
  split into several requests and their MP3 streams concatenated.
- Audio is 48 kbps CBR MP3. Duration is derived from byte count, which is exact
  enough for the playback clock.
- A failed language group is skipped rather than failing the whole reply. If no
  group produces audio, the reply ends silently and the reason is in the
  `TTS-EDGE` debug log.
- Clock skew is corrected once from the service's `Date` header if the first
  handshake is refused.
- Requests time out after 30 seconds.

## Third-party notice

The service is Microsoft's public Edge speech endpoint. The bundled
`Sec-MS-GEC` generator and public client token are a dependency-free Dart port
of `rany2/edge-tts` (`src/edge_tts/drm.py`), MIT licensed. See
`docs/THIRD_PARTY_NOTICES.md`.
