# Optional online voice (Microsoft Edge neural TTS)

Kotobashu normally speaks replies with the bundled Supertonic 3 model. Settings →
**Online voice** switches speech to Microsoft Edge's neural service. It is off by
default: an install without a network connection keeps working exactly as before.

## Why this works now

Edge's service cannot detect the language of a chunk, and it accepts only **one
`<voice>` element per SSML request**. Kotobashu already splits every reply into
single-language chunks (`TtsSegmenter`) and labels each one against the active
pair (`TtsLanguageLabeler`, restricted to that pair's two codes). The online
provider groups consecutive chunks with the same label and sends one request per
group, with a native voice chosen from a 31-entry language→voice table. No accent
guessing, and no third language can leak in.

Microsoft rejects SSML containing more than one voice, so the "one combined
multi-voice script" idea is deliberately **not** used. Grouping by language gets
the same result — a seamless native accented reply — with requests the service
actually accepts.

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
  constant is not applied — Edge voices are native speakers of their language.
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
