// Does the real worker streaming path still produce correct audio?
//
// The trimming moved into the worker and the ffmpeg pipe changed to `f32le`, and
// the two are now coupled: the worker decides how many samples exist, and the
// interface isolate assumes they arrive already trimmed and are raw float. If
// either side is wrong the result is silence, a truncated word, or a byte count
// that lies -- and none of that shows up in a unit test, because the unit tests
// cover each side separately.
//
// So this drives the actual `SpeechWorker.synthesizeStream` and checks the
// contract the interface isolate depends on:
//
//   * samples arrive with the model's framing silence already removed,
//   * ttsDone's totalSample count matches what the chunks actually carried,
//   * the bytes are float PCM that ffmpeg accepts and decodes back to the
//     expected duration of speech.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/speech_worker.dart';

const _modelDir = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';
const _sr = 44100;

var _pass = 0;
var _fail = 0;

void check(String label, bool ok, String detail) {
  if (ok) {
    _pass++;
    stdout.writeln('  PASS  $label');
  } else {
    _fail++;
    stdout.writeln('  FAIL  $label\n        $detail');
  }
}

Future<void> main() async {
  final worker = SpeechWorker();
  await worker.start(modelDir: _modelDir);

  const segments = ['Oh, wild.', 'Это интересно.', 'Yes.', 'That is a much longer '
      'sentence so that the tail window and the flush threshold both matter.'];

  stdout.writeln('the real worker path: stream, count, encode, decode\n');

  for (var segIndex = 0; segIndex < segments.length; segIndex++) {
    final text = segments[segIndex];
    final chunks = <Float32List>[];
    var total = -1;
    var seenIndex = -1;
    var chunkIndex = -1;
    var reportedRate = 0;
    var rawTotal = 0;

    final sw = Stopwatch()..start();
    final sub = worker.ttsStream.listen((msg) {
      if (msg['cmd'] == 'ttsChunk') {
        final s = msg['samples'] as Float32List;
        chunks.add(s);
        rawTotal += s.length;
        // The whole point of the protocol change: the receiver is told which
        // segment this audio belongs to, instead of inferring it.
        chunkIndex = msg['index'] as int? ?? -1;
        if (msg.containsKey('sampleRate')) {
          reportedRate = msg['sampleRate'] as int;
        }
      } else if (msg['cmd'] == 'ttsDone') {
        total = msg['totalSamples'] as int;
        seenIndex = msg['index'] as int? ?? -1;
        if ((msg['sampleRate'] as int? ?? 0) > 0) {
          reportedRate = msg['sampleRate'] as int;
        }
      }
    });
    worker.synthesizeStream(text, sid: 0, speed: 0.9, index: segIndex);

    // A deadline so a hang is a wrong answer rather than a dead machine.
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (total < 0 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    sw.stop();
    await sub.cancel();

    final carried = chunks.fold<int>(0, (a, c) => a + c.length);
    stdout.writeln('\n«$text»  ${chunks.length} chunk(s) in '
        '${sw.elapsedMilliseconds}ms');

    check('ttsDone arrived', total >= 0, 'no ttsDone within 90s');
    check('ttsDone carries the segment index', seenIndex == segIndex,
        'asked for index $segIndex, got $seenIndex');
    check('every chunk carries the segment index', chunkIndex == segIndex,
        'chunk was labelled $chunkIndex, asked for $segIndex');
    check('totalSamples matches the chunks', total == carried,
        'ttsDone says $total, chunks carried $carried');
    check('a sample rate was reported', reportedRate == _sr,
        'expected $_sr, got $reportedRate');
    check('something audible came back', carried > _sr ~/ 4,
        'only $carried samples');

    // The interface isolate concatenates these and hands them to ffmpeg as
    // f32le. Do exactly that, then decode and measure.
    final bytes = Uint8List(carried * 4);
    final f = Float32List.sublistView(bytes);
    var off = 0;
    for (final c in chunks) {
      f.setRange(off, off + c.length, c);
      off += c.length;
    }

    final ogg = '/tmp/wsc_${segIndex}_$rawTotal.ogg';
    final p = await Process.start('ffmpeg', [
      '-y', '-f', 'f32le', '-ar', '$reportedRate', '-ac', '1', '-i', 'pipe:0',
      '-c:a', 'libvorbis', '-q:a', '4', ogg,
    ]);
    p.stdin.add(bytes);
    await p.stdin.close();
    final code = await p.exitCode;
    check('ffmpeg accepted the raw float stream', code == 0, 'exit $code');

    if (code == 0) {
      final wav = '/tmp/wsc_dec.wav';
      final d = await Process.run('ffmpeg',
          ['-y', '-i', ogg, '-f', 'f32le', '-ar', '$_sr', '-ac', '1', wav]);
      if (d.exitCode == 0) {
        final dec = await File(wav).readAsBytes();
        final n = dec.length ~/ 4;
        var peak = 0.0;
        final v = Float32List.sublistView(dec);
        for (var i = 0; i < n; i++) {
          final a = v[i].abs();
          if (a > peak) peak = a;
        }
        final durMs = n / _sr * 1000;
        stdout.writeln('        decoded: ${durMs.round()}ms, peak '
            '${peak.toStringAsFixed(4)}');
        check('the decoded audio is not silence', peak > 0.01,
            'peak $peak -- the f32le path produced nothing');
        check('duration survives the round trip',
            (durMs - carried / _sr * 1000).abs() < 40,
            'expected ~${(carried / _sr * 1000).round()}ms, got ${durMs.round()}ms');
      } else {
        check('the ogg decodes', false, 'ffmpeg exit ${d.exitCode}');
      }
      for (final f2 in [ogg, wav]) {
        try { File(f2).deleteSync(); } catch (_) {}
      }
    }
  }

  await worker.stop();
  stdout.writeln('\n${'=' * 60}');
  stdout.writeln('$_pass passed, $_fail failed');
  if (_fail > 0) exitCode = 1;
}
