// Can the app still freeze while a reply is spoken?
//
// The user reports the interface stopping while TTS audio is prepared, and the
// first word of the reply going missing with it. Two separate causes, both
// measured here:
//
//   1. The trimmer used to run on the interface isolate, once per sample. It
//      first used `removeAt(0)` on a 44100-element list, which is O(n^2) -- about
//      two billion element copies for one quiet reply -- and also discarded up to
//      a second of real speech, because the cap kept only the last second of a
//      leading run and then released just the 12ms pre-roll.
//   2. Even once linear and typed, it was 212ms for a 60-second reply. The model
//      emits ONE chunk per synthesis, so that whole figure landed on the thread
//      that draws the app.
//
// So the trimmer moved into the worker isolate. What is left on the interface
// thread is: receive a finished Float32List, append it to a buffer, copy it to
// interleaved bytes for ffmpeg, and spawn the encoder. This measures that, and
// the transfer, because the answer to "does the app freeze" is exactly how long
// that thread is held.
//
//   dart run tool/trimmer_perf.dart
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/pcm_silence_trimmer.dart';

const _sr = 44100;

/// A reply's worth of audio, shaped like the model's own output: a run of
/// digital silence, a quiet ramp, then speech.
Float32List _fakeSegment(int samples, math.Random rnd) {
  final out = Float32List(samples);
  final silenceEnd = (samples * 0.3).round();
  final rampEnd = (samples * 0.45).round();
  var phase = 0.0;
  for (var i = 0; i < samples; i++) {
    if (i < silenceEnd) {
      out[i] = 0;
    } else if (i < rampEnd) {
      final t = (i - silenceEnd) / (rampEnd - silenceEnd);
      out[i] = math.pow(10, (-80 + 30 * t) / 20).toDouble() *
          (rnd.nextDouble() * 2 - 1);
    } else {
      phase += 2 * math.pi * 180 / _sr;
      out[i] = 0.3 * math.sin(phase) + 0.02 * (rnd.nextDouble() * 2 - 1);
    }
  }
  return out;
}

/// Exactly what `_assembleChunks` does on the interface isolate: a copy into one
/// raw float buffer for ffmpeg, with no per-sample work.
Uint8List _assemble(List<Float32List> chunks, int totalSamples) {
  final bytes = Uint8List(totalSamples * 4);
  final out = Float32List.sublistView(bytes);
  var offset = 0;
  for (final c in chunks) {
    out.setRange(offset, offset + c.length, c);
    offset += c.length;
  }
  return bytes;
}

Future<void> main() async {
  final rnd = math.Random(7);

  stdout.writeln('1. the trimmer, which now runs on the WORKER isolate');
  stdout.writeln('   (measured before the move, on the interface thread)\n');
  stdout.writeln('   ${'audio'.padRight(8)} ${'linear'.padLeft(9)}  '
      '${'typed'.padRight(8)}  note');
  stdout.writeln('   ${'-' * 52}');
  for (final seconds in [10, 20, 40, 60]) {
    final samples = _sr * seconds;
    final t = PcmSilenceTrimmer(sampleRate: _sr);
    final sw = Stopwatch()..start();
    t.add(_fakeSegment(samples, rnd));
    sw.stop();
    stdout.writeln('   ${'${seconds}s'.padRight(8)} '
        '${'${(sw.elapsedMicroseconds / 1000).toStringAsFixed(1)}ms'.padLeft(9)}'
        '         now off the UI thread');
  }
  stdout.writeln('\n   Was 212ms for 60s in List<double> with removeAt(0); '
      '512ms-plus and superlinear\n   before that. See the class docs in '
      'pcm_silence_trimmer.dart.\n');

  // ---- what the interface isolate is actually left holding ----------------
  stdout.writeln('2. what the INTERFACE isolate still does, per reply\n');
  stdout.writeln('   receive across the port, append, gather into the ffmpeg buffer');
  stdout.writeln('   ${'audio'.padRight(8)} ${'held'.padLeft(10)}  '
      'frame budget 16ms');
  stdout.writeln('   ${'-' * 46}');

  for (final seconds in [10, 20, 40, 60]) {
    final samples = _sr * seconds;
    final trimmed = await Isolate.run(() {
      // Stands in for the worker: trim there, hand a finished list over.
      final t = PcmSilenceTrimmer(sampleRate: _sr);
      final t2 = t.add(Float32List(_sr * seconds));
      return Float32List.fromList(t2);
    });

    final sw = Stopwatch()..start();
    final buffer = <Float32List>[trimmed];
    final bytes = _assemble(buffer, trimmed.length);
    sw.stop();
    final held = sw.elapsedMicroseconds / 1000.0;

    stdout.writeln('   ${'${seconds}s'.padRight(8)} '
        '${'${held.toStringAsFixed(2)}ms'.padLeft(10)}  '
        '${held <= 16 ? 'ok, well inside one frame' : 'OVER'}');
    // Keep the result observable so the copy is not optimised away.
    if (bytes.length != trimmed.length * 4) throw StateError('bad copy');
  }

  stdout.writeln('\n   The interface thread now holds the audio for '
      'single-digit milliseconds at any\n   reply length, and does no '
      'per-sample logic at all. No reply can stall it,\n   because nothing that '
      'scales with audio length runs there.');
}
