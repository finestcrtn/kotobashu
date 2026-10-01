// Why is the first second of a reply missing?
//
// The prime suspect is the trimmer: it holds samples back until one exceeds
// -45 dBFS, and its pending buffer is capped at ONE SECOND. If real speech
// starts quietly and stays below that floor for a while, the trimmer keeps
// classifying it as silence, hits the cap, and discards it — a second of audio
// that was generated, and never played. That matches the report exactly,
// including why the speaker-button replay sounds complete: replay goes through
// `speak()`, which has no trimmer in its path.
//
// So this prints the amplitude envelope at the head of a real segment, in 10ms
// buckets, against several floors. If the model's framing silence is genuinely
// near-zero and the speech proper starts well above -60 dBFS, then -45 was
// throwing away speech and a lower floor costs nothing.
//
//   dart run tool/tts_head_probe.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/speech_worker.dart';

const _modelDir = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';
const _sr = 44100;

double db(double v) => v <= 0 ? -999 : 20 * math.log(v) / math.ln10;

List<double> pcm(Uint8List wav) {
  var pos = 12;
  var len = 0;
  while (pos + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(pos, pos + 4));
    final size = ByteData.sublistView(wav, pos + 4, pos + 8)
        .getUint32(0, Endian.little);
    if (id == 'data') {
      len = size;
      pos += 8;
      break;
    }
    pos += 8 + size + (size.isOdd ? 1 : 0);
  }
  final dv = ByteData.sublistView(wav, pos, pos + len);
  return [
    for (var i = 0; i + 1 < len; i += 2) dv.getInt16(i, Endian.little) / 32768.0
  ];
}

Future<void> main() async {
  final worker = SpeechWorker();
  await worker.start(modelDir: _modelDir);

  const probes = ['Oh, wild.', 'That is interesting.', 'Это интересно.', 'Yes.'];
  for (final text in probes) {
    final r = await worker.synthesize(text, sid: 0, speed: 0.9);
    final s = pcm(r.wavData);
    final bucket = _sr ~/ 100; // 10ms
    final line = <String>[];
    for (var i = 0; i < 90; i++) {
      final start = i * bucket;
      if (start >= s.length) break;
      var peak = 0.0;
      for (var k = start; k < (start + bucket).clamp(0, s.length); k++) {
        final a = s[k].abs();
        if (a > peak) peak = a;
      }
      line.add(db(peak).round().toString().padLeft(4));
    }
    stdout.writeln('\n«$text»  (${r.durationMs}ms)');
    stdout.writeln('  10ms-bucket peak dBFS from the start:');
    stdout.writeln('  ${line.join(' ')}');
    for (final floor in [-45, -55, -60, -70]) {
      final lin = math.pow(10, floor / 20).toDouble();
      var i = 0;
      while (i < s.length && s[i].abs() < lin) {
        i++;
      }
      stdout.writeln('  floor ${floor}dBFS -> speech judged to start at '
          '${(i / _sr * 1000).round()}ms');
    }
  }
  await worker.stop();
}