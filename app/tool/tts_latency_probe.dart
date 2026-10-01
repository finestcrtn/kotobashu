// Is the 5.3-second start-up gap inherent, or a bug?
//
// The app reports `TTS-GAP: gapMs=5329` before the first sound of a 53-char
// reply, and `TTS-DONE: 9547ms` for three segments. Two possible causes, with
// opposite fixes:
//
//   A. Supertonic generates the WHOLE utterance before emitting anything, so
//      time-to-first-audio is the full synthesis time. Then per-segment
//      synthesis triples the total, because each segment re-pays it.
//   B. It streams, and something in the app is holding the first chunk back —
//      the trimmer's tail window, the 0.3s flush threshold, or the OGG
//      conversion.
//
// This measures both: when the first chunk arrives relative to the end, and how
// long each of the reply's segments actually takes.
//
//   dart run tool/tts_latency_probe.dart
import 'dart:io';

import 'package:kotoba/src/core/speech/pcm_silence_trimmer.dart';
import 'package:kotoba/src/core/speech/speech_worker.dart';
import 'package:kotoba/src/core/speech/tts_segmenter.dart';

const _modelDir = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';

const _reply = 'Oh, wild. Ты везде хочешь быть. So much walking then.';

Future<void> main() async {
  final worker = SpeechWorker();
  await worker.start(modelDir: _modelDir);

  final segments = TtsSegmenter.segments(_reply);
  stdout.writeln('reply: $_reply');
  stdout.writeln('${segments.length} segments\n');

  // ---- per-segment synthesis latency ---------------------------------------
  stdout.writeln('A. full synthesis per segment (what enqueueText now does)');
  var firstAudio = 0;
  var total = 0;
  for (var i = 0; i < segments.length; i++) {
    final sw = Stopwatch()..start();
    final r = await worker.synthesize(segments[i], sid: 0, speed: 0.9);
    sw.stop();
    total += sw.elapsedMilliseconds;
    if (i == 0) firstAudio = sw.elapsedMilliseconds;
    stdout.writeln('  seg $i  «${segments[i].replaceAll(' ', '·')}»  '
        '${sw.elapsedMilliseconds}ms for ${r.durationMs}ms of audio');
  }
  stdout.writeln('  time to first audio: ${firstAudio}ms   '
      'total synthesis: ${total}ms');

  // ---- the whole reply in one pass, for comparison -------------------------
  final sw1 = Stopwatch()..start();
  final one = await worker.synthesize(_reply, sid: 0, speed: 0.9);
  sw1.stop();
  stdout.writeln('\nB. the whole reply as one synthesis (before this change)');
  stdout.writeln('  ${sw1.elapsedMilliseconds}ms for ${one.durationMs}ms of '
      'audio');

  // ---- does streaming deliver anything early? ------------------------------
  stdout.writeln('\nC. streaming: when does the first chunk arrive?');
  final sw2 = Stopwatch()..start();
  var chunkTimes = <int>[];
  var chunkSizes = <int>[];
  var done = false;
  final sub = worker.ttsStream.listen((msg) {
    if (msg['cmd'] == 'ttsChunk') {
      chunkTimes.add(sw2.elapsedMilliseconds);
      chunkSizes.add((msg['samples'] as List).length);
    } else if (msg['cmd'] == 'ttsDone') {
      done = true;
    }
  });
  worker.synthesizeStream(segments.first, sid: 0, speed: 0.9);
  final deadline = DateTime.now().add(const Duration(seconds: 90));
  while (!done && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  sw2.stop();
  await sub.cancel();
  stdout.writeln('  ${chunkSizes.length} chunk(s), first at '
      '${chunkTimes.isEmpty ? -1 : chunkTimes.first}ms, '
      'total ${sw2.elapsedMilliseconds}ms');
  if (chunkTimes.isNotEmpty) {
    final gaps = <String>[];
    for (var i = 1; i < chunkTimes.length; i++) {
      gaps.add('+${chunkTimes[i] - chunkTimes[i - 1]}ms');
    }
    stdout.writeln('  chunk times: ${chunkTimes.take(8).join(', ')}'
        '${gaps.isEmpty ? '' : '  deltas ${gaps.take(6).join(', ')}'}');
  }

  // ---- what the app adds on top: trimmer + the 0.3s flush threshold --------
  stdout.writeln('\nD. what the trimmer and the flush threshold cost');
  {
    final t = PcmSilenceTrimmer(sampleRate: 44100);
    // Synthesized above as `one`; measure how long the trimmer takes to emit
    // its first 0.3s, which is when the first OGG can be produced.
    sw2.reset();
    final raw = _pcm(one.wavData);
    var emitted = 0;
    var firstFlushAt = -1;
    for (var i = 0; i < raw.length; i += 2048) {
      final out = t.add(raw.sublist(i, (i + 2048).clamp(0, raw.length)));
      emitted += out.length;
      if (firstFlushAt < 0 && emitted >= (44100 * 3) ~/ 10) {
        firstFlushAt = sw2.elapsedMicroseconds ~/ 1000;
      }
    }
    stdout.writeln('  trimmer reached the 0.3s flush point in ${firstFlushAt}ms '
        '(it is pure arithmetic over already-received audio)');
  }

  await worker.stop();
}

List<double> _pcm(List<int> wav) {
  var pos = 12;
  var len = 0;
  while (pos + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(pos, pos + 4));
    final size = wav.length >= pos + 8
        ? wav[pos + 4] | (wav[pos + 5] << 8) | (wav[pos + 6] << 16) |
            (wav[pos + 7] << 24)
        : 0;
    if (id == 'data') {
      len = size;
      pos += 8;
      break;
    }
    pos += 8 + size + (size.isOdd ? 1 : 0);
  }
  final out = <double>[];
  for (var i = pos; i + 1 < pos + len; i += 2) {
    out.add((wav[i] | (wav[i + 1] << 8)) / 32768.0);
  }
  return out;
}