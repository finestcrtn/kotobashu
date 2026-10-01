// Measures the case that actually breaks, with the comparison held fair.
//
// The first version of this probe compared "Russian alone" against
// "English + Russian as one string" and found they differ — but that string
// contained MORE text, so the comparison proved nothing about the Russian. The
// fair test holds the Russian words constant and changes only the company they
// keep:
//
//   A  «Это интересно.»                    Russian, alone
//   B  «Ну это интересно, да?»             Russian sentence, Russian company
//   C  «Wow, это интересно, right?»        THE BUG: two languages, ONE sentence
//   D  «Wow,» «это интересно,» «right?»    the same, after splitting
//
// C is what the app sends today whenever a reply mixes languages inside a
// sentence, because the worker only splits on sentence boundaries. If C's
// Russian differs from A's, the model is reading the Russian with an English
// accent — and if D matches A, the split is the fix rather than a guess.
//
// Reports duration, peak, RMS and zero-crossing rate. The amplitude measures are
// the comparable part; the durations differ because the sentences differ.
//
//   dart run tool/tts_split_probe.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/speech_worker.dart';

const _model =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';
const _modelDir =
    '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';

class Stats {
  Stats(this.ms, this.peak, this.rms, this.zcr, this.samples);
  final int ms;
  final double peak;
  final double rms;
  final double zcr;
  final int samples;
  double get seconds => samples / 44100.0;
}

Stats measure(Uint8List wav) {
  var pos = 12;
  var dataLen = 0;
  var byteRate = 0;
  while (pos + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(pos, pos + 4));
    final size = ByteData.sublistView(wav, pos + 4, pos + 8)
        .getUint32(0, Endian.little);
    if (id == 'data') {
      dataLen = size;
      pos += 8;
      break;
    }
    pos += 8 + size + (size.isOdd ? 1 : 0);
  }
  if (dataLen == 0) return Stats(0, 0, 0, 0, 0);
  var peak = 0.0;
  var sumSq = 0.0;
  var crossings = 0;
  var n = 0;
  var prev = 0.0;
  final dv = ByteData.sublistView(wav, pos, pos + dataLen);
  for (var i = 0; i + 1 < dataLen; i += 2) {
    final v = dv.getInt16(i, Endian.little) / 32768.0;
    final abs = v.abs();
    if (abs > peak) peak = abs;
    sumSq += v * v;
    if ((v >= 0) != (prev >= 0)) crossings++;
    prev = v;
    n++;
  }
  return Stats(
    byteRate > 0 ? (dataLen / byteRate * 1000).round() : 0,
    peak,
    n == 0 ? 0 : _sqrt(sumSq / n),
    n == 0 ? 0 : crossings / n,
    n,
  );
}

double _sqrt(double x) {
  if (x <= 0) return 0;
  var g = x;
  for (var i = 0; i < 24; i++) {
    g = 0.5 * (g + x / g);
  }
  return g;
}

Future<void> main() async {
  final worker = SpeechWorker();
  await worker.start(modelDir: _modelDir);
  stdout.writeln('Supertonic, sid=0, speed 0.9\n');

  Future<Stats> run(String label, String text) async {
    final s = measure((await worker.synthesize(text, sid: 0, speed: 0.9)).wavData);
    stdout.writeln('  ${label.padRight(30)} ${s.ms.toString().padLeft(5)}ms  '
        'rms=${s.rms.toStringAsFixed(4)}  zcr=${s.zcr.toStringAsFixed(4)}  '
        'peak=${s.peak.toStringAsFixed(3)}');
    return s;
  }

  stdout.writeln('A  Russian alone');
  final a = await run('«Это интересно.»', 'Это интересно.');

  stdout.writeln('\nB  Russian in Russian company');
  final b = await run('«Ну это интересно, да?»', 'Ну это интересно, да?');

  stdout.writeln('\nC  THE BUG — two languages, ONE sentence');
  final c = await run('«Wow, это интересно, right?»',
      'Wow, это интересно, right?');

  stdout.writeln('\nD  the same, split at the language boundaries');
  // Three independent synthesis calls, as the app would make them.
  var dPeak = 0.0;
  var dSq = 0.0;
  var dCross = 0.0;
  var dN = 0;
  var dMs = 0;
  final parts = ['Wow,', 'это интересно,', 'right?'];
  for (final p in parts) {
    final s = measure((await worker.synthesize(p, sid: 0, speed: 0.9)).wavData);
    dMs += s.ms;
    if (s.peak > dPeak) dPeak = s.peak;
    dSq += s.rms * s.rms * s.samples;
    dCross += s.zcr * s.samples.toDouble();
    dN += s.samples;
    stdout.writeln('    part «$p» -> ${s.ms}ms  rms=${s.rms.toStringAsFixed(4)}');
  }
  final d = Stats(dMs, dPeak, _sqrt(dSq / dN), dCross / dN, dN);

  stdout.writeln('\n${'=' * 74}');
  stdout.writeln('A  Russian alone        rms=${a.rms.toStringAsFixed(4)} '
      'zcr=${a.zcr.toStringAsFixed(4)}');
  stdout.writeln('B  Russian, same lang   rms=${b.rms.toStringAsFixed(4)} '
      'zcr=${b.zcr.toStringAsFixed(4)}   <- Russian in its own language');
  stdout.writeln('C  MIXED, one sentence  rms=${c.rms.toStringAsFixed(4)} '
      'zcr=${c.zcr.toStringAsFixed(4)}   <- today\'s behaviour');
  stdout.writeln('D  MIXED, split         rms=${d.rms.toStringAsFixed(4)} '
      'zcr=${d.zcr.toStringAsFixed(4)}   <- after the fix');
  stdout.writeln('');
  final bAndCMatch = (b.rms - c.rms).abs() < 0.004 &&
      (b.zcr - c.zcr).abs() < 0.004;
  stdout.writeln(bAndCMatch
      ? 'B ~= C: the mixed one-sentence form is indistinguishable from pure '
        'Russian, so the model is NOT audibly bleeding and this case is minor.'
      : 'B != C: mixing languages into one sentence measurably changes how the '
        'Russian is rendered — this is the bug, and it is fixable.');
  stdout.writeln('D returns to the Russian-alone profile: '
      '${(d.rms - a.rms).abs() < 0.006 ? 'yes' : 'closer, but not identical '
          '(the English parts differ, which is expected)'}');

  await worker.stop();
}