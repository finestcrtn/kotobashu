# Optional online voice (Microsoft Edge neural TTS)

Kotobashu normally speaks replies with the bundled Supertonic 3 model. Settings →
**Online voice** switches speech to Microsoft Edge's neural service. It is off by
default: an install without a network connection keeps working exactly as before.

Onboarding asks this alongside the other starting choices on the "How should it
work?" page: Local speech or Online speech. Voices are not picked there —
they cannot be auditioned before the models exist — so the choice is just one
pair of cards, with the voice pickers living in Settings → Voice. Choosing
Online speech skips the 145 MB Supertonic download entirely — nothing is fetched
that will not be used. If you change your mind later, Settings → Voice → Local shows a
verified, resumable download button for the offline voice and starts the local
engine as soon as it finishes; no restart is needed.

## Why this works now

Edge's service accepts only **one `<voice>` element per SSML request**.
Kotobashu already splits every reply into single-language chunks (`TtsSegmenter`)
and labels each one against the active pair (`TtsLanguageLabeler`, restricted to
that pair's two codes). The online provider groups consecutive chunks with the
same label and sends one request per group. Every group uses the **same
multilingual persona**, so an English sentence followed by a French one sounds
like one person rather than two different speakers. No third language can leak
in, because the labeler only ever chooses between the active pair's codes.

Microsoft rejects SSML containing more than one voice **and** the
`<lang xml:lang>` element on this endpoint (both verified: `1007 SSML is
invalid`). A "one script, many tagged languages" request is therefore
impossible. The good news is that the multilingual persona detects the
language of each sentence by itself: verified with word-boundary metadata on a
Japanese + English reply, every word in both languages was spoken. So the
whole reply goes in **one** request with one voice.

That change matters in practice. Measured on a mixed five-chunk reply:

| Path | Generation time | Audio length |
|---|---|---|
| One request per language group (old) | 5.5–10.6 s | 14.4 s |
| One combined request, new socket each time | 1.3–4.9 s | 14.1 s |
| One combined request, reused socket | 0.5–0.7 s (cached text), 4–17 s (unique text) | 14.1 s |

The old path also occasionally lost a chunk when one of its several handshakes
dropped, and played a gap between groups. Both are gone: there is one audio
file, one playback, and a dropped request is retried once on a fresh socket.
The client keeps a single WebSocket open across replies and sends `speech.config`
once; parts of a very long reply go over the same socket, so no second TLS
handshake is paid. Requests are serialized because Edge's audio frames carry
no request id that could separate overlapping calls. Unique replies are still
service-bound — roughly real time to a little faster — but the app no longer
adds a handshake per chunk on top of that.

### The persona

Four Edge voices are documented for 77 languages / 91 locales, a superset of
the app's 31 codes. All four are selectable in **Settings → Voice → Online**:
Ava (female, lively), Emma (female, friendly), Brian (male, calm) and Andrew
(male, clear). Ava is first in the picker and is the default. Each is ONE speaker across every language,
so a mixed-language reply sounds like one person. There is deliberately no
per-language voice lookup: locale-specific Edge voices are different speakers,
and no persona in the catalog has versions across our languages. Tapping play
on a persona generates a short "This is my voice." clip from the service on the
spot — no clips are bundled.

Changing the persona or the online rate applies to the next reply; the current
reply keeps the speaker and speed it started with.

## What is reused

Nothing about playback changes. Each group's MP3 is filed as a segment in the
same ordered queue as offline synthesis, so these keep working identically:

- sequential, submission-order playback;
- the "Thinking" → "Speaking" state machine and karaoke text reveal;
- replay of the last reply (files are cached, no second network request);
- stop / new-chat interruption;
- per-pair language labels for any supported language pair.

The online provider needs no downloaded TTS models. It works on a fresh install
as soon as the user enables it. Generated audio is cached for replay; only new
replies need a connection.

## Behaviour and limits

- Online TTS has its own speed slider on the same page, independent of the
  local model's speed. Both use the 0.5–1.0 range so the two feel identical.
  The value becomes an SSML `prosody rate`; the CJK slowdown constant is not
  applied — the multilingual voice reads each language on its own terms.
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
