// Did switching the ffmpeg pipe to f32le change the audio?
//
// The interface isolate used to convert the model's floats to int16 itself, one
// sample at a time, and that per-sample loop was the last thing that could still
// freeze the app (44ms for a 60-second reply). ffmpeg reads `f32le` natively and
// narrows to int16 itself, so the conversion was removed from the app entirely.
//
// That is only safe if the two paths really are the same audio. It is not obvious:
// ffmpeg's f32->s16 step involves its own dithering and rounding, and the app's
// old code clamped to [-1, 1] before scaling while ffmpeg clips as it converts.
//
// So this encodes the SAME real synthesised segment down both pipes, decodes both
// back, and compares them. Duration, peak level, and the sample-level difference
// between the two are all printed, because "it sounded fine" is not a check.
//
//   dart run tool/f32_pipe_check.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:kotoba/src/core/speech/pcm_silence_trimmer.dart';
import 'package:kotoba/src/core/speech/speech_worker.dart';

const _modelDir = '/home/finestcrtn/.local/share/com.kotoba.kotoba/models';
const _sr = 44100;

Future<Uint8List> _encode(Uint8List raw, String fmt) async {
  final out = '/tmp/f32check_$fmt.ogg';
  final p = await Process.start('ffmpeg', [
    '-y', '-f', fmt, '-ar', '$_sr', '-ac', '1', '-i', 'pipe:0',
    '-c:a', 'libvorbis', '-q:a', '4', out,
  ]);
  p.stdin.add(raw);
  await p.stdin.close();
  final code = await p.exitCode;
  if (code != 0) throw StateError('ffmpeg $fmt failed: exit $code');
  return File(out).readAsBytes();
}

Future<Float32List> _decode(String path) async {
  final raw = '/tmp/f32check_dec.wav';
  final p = await Process.run('ffmpeg', [
    '-y', '-i', path, '-f', 'f32le', '-ar', '$_sr', '-ac', '1', raw,
  ]);
  if (p.exitCode != 0) throw StateError('decode failed');
  final bytes = await File(raw).readAsBytes();
  return Float32List.sublistView(bytes);
}

double peak(List<double> a) {
  var m = 0.0;
  for (final v in a) {
    final x = v.abs();
    if (x > m) m = x;
  }
  return m;
}

double rms(List<double> a) {
  var s = 0.0;
  for (final v in a) {
    s += v * v;
  }
  return math.sqrt(s / (a.isEmpty ? 1 : a.length));
}

Future<void> main() async {
  final worker = SpeechWorker();
  await worker.start(modelDir: _modelDir);

  const probes = [
    'Oh, wild.',
    'That is interesting.',
    'Это интересно.',
  ];

  for (final text in probes) {
    final r = await worker.synthesize(text, sid: 0, speed: 0.9);
    final samples = _pcm(r.wavData);
    final trimmer = PcmSilenceTrimmer(sampleRate: _sr);
    final trimmed = trimmer.add(samples);
    final tail = trimmer.finish();
    final all = Float32List(trimmed.length + tail.length)
      ..setRange(0, trimmed.length, trimmed)
      ..setRange(trimmed.length, trimmed.length + tail.length, tail);

    // Path A: what the app used to do -- per-sample clamp and scale to int16.
    final asS16 = Uint8List(all.length * 2);
    final bd = ByteData.sublistView(asS16);
    for (var i = 0; i < all.length; i++) {
      bd.setInt16(i * 2, (all[i].clamp(-1.0, 1.0) * 32767).toInt(),
          Endian.little);
    }
    // Path B: what the app does now -- the model's own floats, untouched.
    final asF32 = Uint8List(all.length * 4);
    Float32List.sublistView(asF32).setRange(0, all.length, all);

    await _encode(asS16, 's16le');
    await _encode(asF32, 'f32le');
    final a = await _decode('/tmp/f32check_s16le.ogg');
    final b = await _decode('/tmp/f32check_f32le.ogg');

    final n = math.min(a.length, b.length);
    var maxDiff = 0.0, sumSq = 0.0;
    for (var i = 0; i < n; i++) {
      final d = (a[i] - b[i]).abs();
      if (d > maxDiff) maxDiff = d;
      sumSq += d * d;
    }
    final noiseRms = n == 0 ? 0.0 : math.sqrt(sumSq / n);

    stdout.writeln('\n«$text»  ${all.length} samples '
        '(${(all.length / _sr * 1000).round()}ms)');
    stdout.writeln('  s16le  ${(a.length / _sr * 1000).round()}ms  '
        'peak=${peak(a).toStringAsFixed(4)}  '
        'rms=${rms(a).toStringAsFixed(4)}');
    stdout.writeln('  f32le  ${(b.length / _sr * 1000).round()}ms  '
        'peak=${peak(b).toStringAsFixed(4)}  '
        'rms=${rms(b).toStringAsFixed(4)}');
    stdout.writeln('  difference: max=${maxDiff.toStringAsFixed(5)}  '
        'rms=${noiseRms.toStringAsFixed(6)}');
    final lenMatch = (a.length - b.length).abs() <= _sr ~/ 50;
    final levelOk = (peak(a) - peak(b)).abs() < 0.02;
    final diffOk = noiseRms < 0.002;
    // A comparison between two silent buffers is identical and therefore
    // "equal", and it proves nothing. This check exists precisely because an
    // earlier version of it passed on pure silence: both paths were fed an
    // all-zero array and the diff was 0.00000 at every sample. So real audio is
    // now a precondition, not an assumption.
    final audible = peak(a) > 0.01;
    final ok = lenMatch && levelOk && diffOk && audible;
    stdout.writeln('  ${ok ? 'PASS' : 'FAIL'} '
        '- same length ${lenMatch ? 'yes' : 'NO'}, '
        'same level ${levelOk ? 'yes' : 'NO'}, '
        'difference inaudible ${diffOk ? 'yes' : 'NO'}'
        '${audible ? '' : ', AND THE INPUT WAS SILENT SO THIS PROVES NOTHING'}');
  }

  await worker.stop();
  for (final f in ['/tmp/f32check_s16le.ogg', '/tmp/f32check_f32le.ogg',
                   '/tmp/f32check_dec.wav']) {
    try { File(f).deleteSync(); } catch (_) {}
  }
}

/// int16 WAV -> float, so the probe can trim exactly what the app would.
Float32List _pcm(Uint8List wav) {
  var pos = 12, len = 0;
  while (pos + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(pos, pos + 4));
    final size = ByteData.sublistView(wav, pos + 4, pos + 8)
        .getUint32(0, Endian.little);
    if (id == 'data') { len = size; pos += 8; break; }
    pos += 8 + size + (size.isOdd ? 1 : 0);
  }
  final dv = ByteData.sublistView(wav, pos, pos + len);
  final out = Float32List(len ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = dv.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return out;
}
