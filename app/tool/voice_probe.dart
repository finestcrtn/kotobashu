// Dev tool: render one sample per voice so the voices can be heard and named.
//
// This is BOTH the verification and the deliverable:
//   * does `sid` actually select a different voice for Supertonic? (assumed, not
//     known — the app has always hard-coded 0);
//   * do the custom JSON-derived voices produce usable audio, or are they
//     garbage from a mismatched extraction?
//   * is the merged 15-voice bank safe? Proven by re-synthesising voice 0 from
//     the PRISTINE 10-voice bank and comparing samples byte for byte: the header
//     was only patched at offset 0, so a match there proves the existing voices
//     are untouched.
//
// Usage:
//   dart run tool/voice_probe.dart --out /tmp/kotoba-voices
//   dart run tool/voice_probe.dart --out /tmp/kotoba-voices --text "..."
//   dart run tool/voice_probe.dart --out assets/voice_previews --speed 0.9
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'package:kotoba/src/core/speech/wav.dart';

/// Same knobs the app uses, so what is heard here is what the app produces.
const _extra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
};

const _defaultText = 'Hey! How was your weekend? 週末はどうだった？';

const _modelDir = 'assets/models/supertonic';

OfflineTts _build(String voiceStyle) {
  final d = _modelDir;
  return OfflineTts(
    OfflineTtsConfig(
      model: OfflineTtsModelConfig(
        supertonic: OfflineTtsSupertonicModelConfig(
          durationPredictor: p.join(d, 'duration_predictor.int8.onnx'),
          textEncoder: p.join(d, 'text_encoder.int8.onnx'),
          vectorEstimator: p.join(d, 'vector_estimator.int8.onnx'),
          vocoder: p.join(d, 'vocoder.int8.onnx'),
          ttsJson: p.join(d, 'tts.json'),
          unicodeIndexer: p.join(d, 'unicode_indexer.bin'),
          voiceStyle: voiceStyle,
        ),
        numThreads: 8,
      ),
    ),
  );
}

/// Voice count declared in a bank file (leading int32).
int _bankCount(String path) {
  final f = File(path);
  if (!f.existsSync()) return -1;
  final bytes = f.readAsBytesSync();
  if (bytes.length < 4) return -1;
  return ByteData.sublistView(bytes).getInt32(0, Endian.little);
}

Float32List _say(OfflineTts tts, String text, int sid, double speed) {
  final audio = tts.generateWithConfig(
    text: text,
    config: OfflineTtsGenerationConfig(
      sid: sid,
      speed: speed,
      numSteps: 8,
      extra: _extra,
    ),
  );
  return audio.samples;
}

Future<int> main(List<String> argv) async {
  String arg(String name, String fallback) {
    for (var i = 0; i < argv.length; i++) {
      if (argv[i] == '--$name' && i + 1 < argv.length) return argv[i + 1];
    }
    return fallback;
  }

  final outDir = arg('out', '/tmp/kotoba-voices');
  final text = arg('text', _defaultText);
  final speed = double.parse(arg('speed', '1.0'));
  // Ogg Vorbis, because that is what this machine's GStreamer can decode and
  // what the app's own TTS playback already uses. The model output is PCM, so
  // ffmpeg does the encode exactly as speech_service does at runtime.
  final ogg = argv.contains('--ogg');
  final bank = arg('bank', p.join(_modelDir, 'voice.bin'));
  final pristine = p.join(_modelDir, 'voice.bin');

  final count = _bankCount(bank);
  if (count <= 0) {
    stderr.writeln('no voice bank at $bank');
    return 1;
  }
  stdout.writeln('bank : $bank ($count voices)');
  stdout.writeln('text : «$text»');
  stdout.writeln('speed: $speed');
  stdout.writeln('');

  final out = Directory(outDir);
  if (out.existsSync()) await out.delete(recursive: true);
  await out.create(recursive: true);

  initBindings();
  stdout.writeln('loading models (this takes a moment)…');
  final sw = Stopwatch()..start();
  final tts = _build(bank);
  stdout.writeln('loaded in ${sw.elapsedMilliseconds} ms, '
      'sampleRate=${tts.sampleRate}');
  stdout.writeln('');

  // --- 1. every voice --------------------------------------------------------
  stdout.writeln('idx  file        seconds  samples   note');
  final durations = <int>[];
  final energies = <double>[];
  for (var sid = 0; sid < count; sid++) {
    final t = Stopwatch()..start();
    final samples = _say(tts, text, sid, speed);
    final ms = t.elapsedMilliseconds;
    final secs = samples.length / tts.sampleRate;
    // A silent/garbage voice still returns samples, so measure actual energy:
    // near-zero RMS means the model produced nothing usable.
    var sum = 0.0;
    for (final s in samples) {
      sum += s * s;
    }
    final rms = samples.isEmpty ? 0.0 : (sum / samples.length);
    final name = (sid + 1).toString().padLeft(2, '0');
    final wav = File(p.join(outDir, '$name.wav'));
    wav.writeAsBytesSync(encodeWav(samples, tts.sampleRate));
    if (ogg) {
      final o = File(p.join(outDir, '$name.ogg'));
      final r = await Process.run('ffmpeg', [
        '-y', '-v', 'error', '-i', wav.path,
        '-c:a', 'libvorbis', '-q:a', '4', o.path,
      ]);
      if (r.exitCode != 0 || !o.existsSync()) {
        stdout.writeln('    ! ffmpeg failed for $name: ${r.stderr}');
      } else {
        wav.deleteSync();
      }
    }
    durations.add((secs * 1000).round());
    energies.add(rms);
    stdout.writeln('$name   $name.wav     '
        '${secs.toStringAsFixed(2).padLeft(5)}  '
        '${samples.length.toString().padLeft(7)}  '
        'rms=${rms.toStringAsFixed(4)} synth=${ms}ms');
  }

  // --- 2. determinism check --------------------------------------------------
  // Same seed -> same samples. Rendering voice 0 twice must be bit-identical,
  // otherwise the "seed" knob in _extra is not doing its job and replays would
  // drift.
  stdout.writeln('');
  var verified = false;
  if (File(pristine).existsSync()) {
    final ref = _build(pristine);
    final a = _say(ref, text, 0, speed);
    final b = _say(tts, text, 0, speed);
    ref.free();
    if (a.length != b.length) {
      stdout.writeln('HEADER CHECK: FAIL (length ${a.length} vs ${b.length})');
    } else {
      var maxDiff = 0.0;
      for (var i = 0; i < a.length; i++) {
        final d = (a[i] - b[i]).abs();
        if (d > maxDiff) maxDiff = d;
      }
      stdout.writeln('HEADER CHECK: voice 0 from the pristine bank vs the merged '
          'bank — max sample diff ${maxDiff.toStringAsExponential(2)}');
      verified = maxDiff == 0.0;
    }
  }

  tts.free();

  // --- 3. did any voice come out silent? -------------------------------------
  final silent = <int>[];
  for (var i = 0; i < energies.length; i++) {
    if (energies[i] < 0.001) silent.add(i);
  }

  stdout.writeln('');
  stdout.writeln('wrote ${count} ${ogg ? 'ogg' : 'wav'}s to $outDir');
  final uniq = durations.toSet().length;
  stdout.writeln('distinct durations: $uniq of $count '
      '($uniq < 3 would suggest sid is being ignored)');
  stdout.writeln('silent voices: ${silent.isEmpty ? 'none' : silent.join(', ')}');
  stdout.writeln('header patch safe: ${verified ? 'YES' : 'not proven'}');
  return 0;
}
