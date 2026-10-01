// Splitting a reply into N parts means N synthesis calls, and every call pads
// its audio with silence at both ends. Those pads are audible as a stutter
// between sentences — which is the thing that would make a fix worse than the
// bug it fixes.
//
// So this measures the padding directly: how many milliseconds of near-silence
// does each synthesized segment carry at its start and end, and therefore how
// much dead air a 1-part reply would gain by becoming a 5-part one.
//
//   dart run tool/tts_pad_probe.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/speech_worker.dart';

const _modelDir =
    '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';
const _rate = 44100;

class Pad {
  Pad(this.totalMs, this.leadMs, this.tailMs, this.internals);
  final int totalMs;

  /// Near-silence at the head / tail, in ms.
  final int leadMs;
  final int tailMs;

  /// Every internal run of silence longer than 60 ms, in ms.
  final List<int> internals;
}

Pad measurePad(Uint8List wav, {double floorDb = -45}) {
  final samples = _pcm(wav);
  if (samples.isEmpty) return Pad(0, 0, 0, const []);
  final floor = math.pow(10, floorDb / 20).toDouble();

  bool silent(double v) => v.abs() < floor;

  var lead = 0;
  while (lead < samples.length && silent(samples[lead])) {
    lead++;
  }
  var tail = 0;
  while (tail < samples.length - lead && silent(samples[samples.length - 1 - tail])) {
    tail++;
  }

  final internals = <int>[];
  var run = 0;
  for (var i = lead; i < samples.length - tail; i++) {
    if (silent(samples[i])) {
      run++;
    } else {
      if (run > _rate * 0.06) {
        internals.add((run / _rate * 1000).round());
      }
      run = 0;
    }
  }

  return Pad(
    (samples.length / _rate * 1000).round(),
    (lead / _rate * 1000).round(),
    (tail / _rate * 1000).round(),
    internals,
  );
}

List<double> _pcm(Uint8List wav) {
  var pos = 12;
  var dataLen = 0;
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
  if (dataLen == 0) return const [];
  final dv = ByteData.sublistView(wav, pos, pos + dataLen);
  final out = <double>[];
  for (var i = 0; i + 1 < dataLen; i += 2) {
    out.add(dv.getInt16(i, Endian.little) / 32768.0);
  }
  return out;
}

Future<void> main() async {
  final worker = SpeechWorker();
  await worker.start(modelDir: _modelDir);

  // Short fragments are where padding hurts most: they are mostly padding.
  const probes = [
    'Okay.',
    'Wow,',
    'это интересно,',
    'right?',
    'Sure.',
    "That's interesting.",
    'Это интересно.',
    'I get it.',
    'Not bad.',
    'Yeah.',
  ];

  var totalPad = 0;
  var totalMs = 0;
  stdout.writeln('per-segment silence padding (floor -45 dBFS)\n');
  for (final p in probes) {
    final pad = measurePad(
        (await worker.synthesize(p, sid: 0, speed: 0.9)).wavData);
    totalPad += pad.leadMs + pad.tailMs;
    totalMs += pad.totalMs;
    stdout.writeln('  «${p.padRight(20)}» total=${pad.totalMs.toString().padLeft(5)}ms  '
        'lead=${pad.leadMs.toString().padLeft(4)}ms  '
        'tail=${pad.tailMs.toString().padLeft(4)}ms  '
        'pad=${((pad.leadMs + pad.tailMs) / pad.totalMs * 100).round()}%');
  }

  final avgPad = totalPad / probes.length;
  final avgMs = totalMs / probes.length;
  stdout.writeln('\n${'=' * 74}');
  stdout.writeln('average per segment: ${avgMs.round()}ms of audio, '
      '${avgPad.round()}ms of silence at its edges');
  stdout.writeln('so a reply split into N parts carries '
      '~${(avgPad * probes.length).round()}ms '
      'of edge padding, against ${avgMs.round()}ms of real audio per part.');
  stdout.writeln('');
  for (final n in [2, 3, 4, 5, 6]) {
    stdout.writeln('  $n parts -> about ${(avgPad * n).round()}ms of edge '
        'silence; at ~300ms/second of speech that is '
        '${(avgPad * n / 300 * 100).round()}% extra air');
  }
  stdout.writeln('\nThis is what has to be trimmed for the split to sound '
      'natural rather than stuttery.');

  await worker.stop();
}