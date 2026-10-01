// End-to-end audio check for the split, without the LLM and without speakers.
//
// Renders a realistic mixed reply two ways through the REAL model and the REAL
// pipeline — the segmenter, then one synthesis per segment, then the trimmer —
// and reports what a listener would actually get:
//
//   BEFORE  the whole reply in one synthesis (what the app did)
//   AFTER   one synthesis per language, each edge-trimmed
//
// The claim being checked is the join quality, not the accent. Accent was
// attempted in `tts_split_probe.dart` and is NOT measurable from the signal —
// RMS and zero-crossing rate are within noise for pure, mixed and split
// Russian. What IS measurable, and what would make the fix worse than the bug,
// is the silence between parts: every independent synthesis carries ~430ms in
// front and ~500ms behind (see `tts_pad_probe.dart`), so this reports the
// measured gap between consecutive parts and the total duration.
//
//   dart run tool/tts_join_probe.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/pcm_silence_trimmer.dart';
import 'package:kotoba/src/core/speech/speech_worker.dart';
import 'package:kotoba/src/core/speech/tts_segmenter.dart';

const _modelDir = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';

/// A reply in the shape this app actually produces: the learner's target
/// language with the native language folded in.
const _reply =
    "That's interesting. Это интересно. Really? Отлично, давай! "
    "Когда я был в Москве, I visited the Kremlin, и это было здорово.";

class Render {
  Render(this.totalMs, this.speechMs, this.leadMs, this.tailMs,
      this.internalGapsMs, this.parts);
  final int totalMs;
  final int speechMs;
  final int leadMs;
  final int tailMs;

  /// Every silent run longer than 60ms inside the joined audio. This is the
  /// stutter: each one is a pause a listener hears between two sentences.
  final List<int> internalGapsMs;
  final int parts;

  int get gapTotal => internalGapsMs.fold(0, (a, b) => a + b);
}

Render analyse(List<double> pcm, int sr, int parts) {
  const floor = 1e-4; // about -80 dBFS: the model's true digital silence
  var total = 0;
  var speech = 0;
  var lead = 0;
  var tail = 0;
  final gaps = <int>[];
  var run = 0;
  var seen = false;

  for (final v in pcm) {
    total++;
    final loud = v.abs() >= floor;
    if (loud) {
      speech++;
      if (!seen) {
        lead = run;
        seen = true;
      } else if (run > sr * 0.06) {
        gaps.add((run / sr * 1000).round());
      }
      run = 0;
    } else {
      run++;
    }
  }
  tail = run;
  return Render((total / sr * 1000).round(), (speech / sr * 1000).round(),
      (lead / sr * 1000).round(), (tail / sr * 1000).round(), gaps, parts);
}

List<double> pcmOf(Uint8List wav) {
  var pos = 12;
  var len = 0;
  var rate = 0;
  while (pos + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(pos, pos + 4));
    final size = ByteData.sublistView(wav, pos + 4, pos + 8)
        .getUint32(0, Endian.little);
    if (id == 'fmt ') {
      rate = ByteData.sublistView(wav, pos + 12, pos + 16)
          .getUint32(0, Endian.little);
    } else if (id == 'data') {
      len = size;
      pos += 8;
      break;
    }
    pos += 8 + size + (size.isOdd ? 1 : 0);
  }
  if (len == 0) return const [];
  final dv = ByteData.sublistView(wav, pos, pos + len);
  return [
    for (var i = 0; i + 1 < len; i += 2) dv.getInt16(i, Endian.little) / 32768.0
  ];
}

Future<void> main() async {
  final worker = SpeechWorker();
  await worker.start(modelDir: _modelDir);

  final segments = TtsSegmenter.segments(_reply);
  stdout.writeln('reply (${_reply.length} chars):');
  stdout.writeln('  $_reply\n');
  stdout.writeln('split into ${segments.length}:');
  for (final s in segments) {
    stdout.writeln('  ${s.length.toString().padLeft(3)} chars  '
        '«${s.replaceAll(' ', '·')}»');
  }
  stdout.writeln('');

  // ---- BEFORE: one synthesis for the whole reply ---------------------------
  final one = await worker.synthesize(_reply, sid: 0, speed: 0.9);
  final before = analyse(pcmOf(one.wavData), 44100, 1);

  // ---- AFTER: one per segment, each trimmed --------------------------------
  final joined = <double>[];
  for (var i = 0; i < segments.length; i++) {
    final r = await worker.synthesize(segments[i], sid: 0, speed: 0.9);
    final raw = pcmOf(r.wavData);
    final trimmer = PcmSilenceTrimmer(sampleRate: 44100);
    // Fed in the chunk sizes the worker streams in, not all at once.
    final out = <double>[];
    for (var k = 0; k < raw.length; k += 2048) {
      out.addAll(
          trimmer.add(raw.sublist(k, (k + 2048).clamp(0, raw.length))));
    }
    out.addAll(trimmer.finish());
    joined.addAll(out);
    stdout.writeln('  part $i: ${r.durationMs}ms raw -> '
        '${(out.length / 44100 * 1000).round()}ms trimmed '
        '(${trimmer.trimmedSamples / 44100 * 1000}ms of padding removed)');
  }
  final after = analyse(joined, 44100, segments.length);

  stdout.writeln('\n${'=' * 72}');
  stdout.writeln('                      BEFORE          AFTER');
  stdout.writeln('  total duration   ${before.totalMs.toString().padLeft(6)}ms'
      '        ${after.totalMs.toString().padLeft(6)}ms');
  stdout.writeln('  of which speech  ${before.speechMs.toString().padLeft(6)}ms'
      '        ${after.speechMs.toString().padLeft(6)}ms');
  stdout.writeln('  leading silence  ${before.leadMs.toString().padLeft(6)}ms'
      '        ${after.leadMs.toString().padLeft(6)}ms');
  stdout.writeln('  trailing silence ${before.tailMs.toString().padLeft(6)}ms'
      '        ${after.tailMs.toString().padLeft(6)}ms');
  stdout.writeln('  gaps > 60ms      '
      '${before.internalGapsMs.length.toString().padLeft(6)}'
      '            ${after.internalGapsMs.length.toString().padLeft(6)}');
  if (after.internalGapsMs.isNotEmpty) {
    stdout.writeln('    sizes (ms)      '
        '${before.internalGapsMs.join(', ').padRight(20)}   '
        '${after.internalGapsMs.join(', ')}');
  }
  stdout.writeln('  parts            ${before.parts.toString().padLeft(6)}'
      '        ${after.parts.toString().padLeft(6)}');

  final extra = after.totalMs - before.totalMs;
  stdout.writeln('\nnet cost of splitting: ${extra >= 0 ? '+' : ''}$extra ms');
  stdout.writeln(extra <= 600
      ? 'PASS — the parts join without a stutter.'
      : 'FAIL — ${extra}ms of extra air is audible as a stutter.');

  await worker.stop();
}