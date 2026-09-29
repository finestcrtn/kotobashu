// Why does the app read the tag aloud when the same tag in a probe file makes
// the sound?
//
// One variable at a time, on the app's OWN sentence from the log, with a
// known-good positive control rendered inside every configuration. The control
// is the essential part: without it, a configuration in which nothing works
// looks the same as a configuration in which this particular sentence does not
// work, and the two were being confused for several rounds.
//
// The app's line, verbatim from 2026-09-29 22:21:14:
//
//   なんで？I just think it goes with reading those kinds of books.
//   You know, the historical context stuff.
//
// and the app's injector put the tag AFTER THE FIRST SENTENCE, which is the
// middle of the utterance — a position no probe ever used, because every probe
// that worked put the tag at the very start or the very end of a short line.
//
// Configurations differ only in the knobs where the app and the probe disagree:
//   speed      app passes _activeSpeed, default 0.9. Every probe used 1.0.
//   extra      the probe passes lang and max_len. The app passes neither, so
//              sherpa's defaults apply (lang "en", max_len 300).
//
//   dart run tool/tag_middle.dart --out /tmp/mid
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'package:kotoba/src/core/speech/wav.dart';

/// Exactly the app's generation knobs: no `lang`, no `max_len`.
const _appExtra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
};

/// The probe's knobs, which produced the sounds the user confirmed.
const _probeExtra = {
  ..._appExtra,
  'lang': 'en',
  'max_len': '1000',
};

const _d = 'assets/models/supertonic';

/// The app's sentence, split at its real boundary.
const _s1 = 'I just think it goes with reading those kinds of books.';
const _s2 = 'You know, the historical context stuff.';
const _ja = 'なんで？';

/// The line that is known to produce a real breath, used as the control in
/// every configuration. If this one is silent under a config, the config is at
/// fault; if it works but the app's line does not, the line is at fault.
const _control = 'I finally made it to the top of the mountain.';

class _Config {
  final String name;
  final double speed;
  final Map<String, Object> extra;
  const _Config(this.name, this.speed, this.extra);
}

const _configs = [
  _Config('app', 0.9, _appExtra),
  _Config('probe', 1.0, _probeExtra),
  _Config('speed1_appExtra', 1.0, _appExtra),
  _Config('speed09_probeExtra', 0.9, _probeExtra),
];

class _Case {
  final String label;
  final String tagged;
  final String control;
  const _Case(this.label, this.tagged, this.control);
}

final _cases = <_Case>[
  _Case('CONTROL_breath', '$_control <breath> <breath>', _control),
  // The app's exact placement: the tag sits BETWEEN two sentences.
  _Case('mid_cough', '$_ja$_s1 <cough> <cough> $_s2', '$_ja$_s1 $_s2'),
  _Case('mid_breath', '$_ja$_s1 <breath> <breath> $_s2', '$_ja$_s1 $_s2'),
  // And the same line with the tag at the very end, as a within-case contrast.
  _Case('end_breath', '$_ja$_s1 $_s2 <breath> <breath>', '$_ja$_s1 $_s2'),
];

Future<int> main(List<String> argv) async {
  final outDir =
      argv.contains('--out') ? argv[argv.indexOf('--out') + 1] : '/tmp/mid';
  final out = Directory(outDir);
  if (out.existsSync()) await out.delete(recursive: true);
  await out.create(recursive: true);
  final listen = Directory(p.join(outDir, 'listen'));
  await listen.create(recursive: true);

  initBindings();
  final tts = OfflineTts(OfflineTtsConfig(
    model: OfflineTtsModelConfig(
      supertonic: OfflineTtsSupertonicModelConfig(
        durationPredictor: p.join(_d, 'duration_predictor.int8.onnx'),
        textEncoder: p.join(_d, 'text_encoder.int8.onnx'),
        vectorEstimator: p.join(_d, 'vector_estimator.int8.onnx'),
        vocoder: p.join(_d, 'vocoder.int8.onnx'),
        ttsJson: p.join(_d, 'tts.json'),
        unicodeIndexer: p.join(_d, 'unicode_indexer.bin'),
        voiceStyle: p.join(_d, 'voice.bin'),
      ),
      numThreads: 8,
    ),
  ));
  // Captured before free(); reading sampleRate off a freed handle produced a
  // malformed gap WAV that ffmpeg silently dropped, which cost a whole round.
  final sr = tts.sampleRate;

  final durations = <String, double>{};

  Future<double> render(String key, String text,
      {required double speed, required Map<String, Object> extra}) async {
    final a = tts.generateWithConfig(
      text: text,
      config: OfflineTtsGenerationConfig(
          sid: 0, speed: speed, numSteps: 8, extra: extra),
    );
    await File(p.join(outDir, '$key.wav'))
        .writeAsBytes(encodeWav(a.samples, sr));
    final d = a.samples.length / sr;
    durations[key] = d;
    return d;
  }

  for (final cfg in _configs) {
    stdout.writeln('--- ${cfg.name}  (speed ${cfg.speed}, '
        'extra: ${cfg.extra.keys.join(",")}) ---');
    for (final c in _cases) {
      final k = '${cfg.name}__${c.label}';
      final t = await render('${k}__tag', c.tagged,
          speed: cfg.speed, extra: cfg.extra);
      final ctl = await render('${k}__ctl', c.control,
          speed: cfg.speed, extra: cfg.extra);
      stdout.writeln('  ${c.label.padRight(16)} '
          'ctl ${ctl.toStringAsFixed(2)}s  tag ${t.toStringAsFixed(2)}s  '
          '(+${(t - ctl).toStringAsFixed(2)})');
    }
    stdout.writeln('');
  }
  tts.free();

  // ---- joined pairs, with the same verification as tag_semantics ----------
  await File(p.join(outDir, '_gap.wav'))
      .writeAsBytes(encodeWav(Float32List((sr * 1.2).round()), sr));

  Future<double> durOf(String f) async {
    if (!File(f).existsSync()) return 0;
    final r = await Process.run('ffprobe', [
      '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', f,
    ]);
    return double.tryParse('${r.stdout}'.trim()) ?? 0;
  }

  Future<void> join(String outName, List<String> keys) async {
    final sb = StringBuffer();
    var expected = 0.0;
    for (final k in keys) {
      final wav = k == 'gap' ? '_gap.wav' : '$k.wav';
      sb.writeln("file '$wav'");
      expected += await durOf(p.join(outDir, wav));
    }
    final list = File(p.join(outDir, '_l.txt'));
    await list.writeAsString(sb.toString());
    final dst = p.join(listen.path, outName);
    final r = await Process.run('ffmpeg', [
      '-y', '-v', 'error', '-f', 'concat', '-safe', '0',
      '-i', list.path, '-c', 'copy', dst,
    ]);
    if (r.exitCode != 0) throw StateError('ffmpeg failed: ${r.stderr}');
    final got = await durOf(dst);
    if ((got - expected).abs() > 0.25) {
      throw StateError('$outName is ${got.toStringAsFixed(2)}s but its parts '
          'total ${expected.toStringAsFixed(2)}s — a join lost content.');
    }
  }

  for (final cfg in _configs) {
    for (final c in _cases) {
      final k = '${cfg.name}__${c.label}';
      await join('${cfg.name}__${c.label}.wav', ['${k}__ctl', 'gap', '${k}__tag']);
    }
  }
  for (final f in ['_l.txt', '_gap.wav']) {
    final file = File(p.join(outDir, f));
    if (file.existsSync()) file.deleteSync();
  }

  stdout.writeln('listen/ — one file per (config x case): control, gap, tagged.');
  for (final cfg in _configs) {
    for (final c in _cases) {
      stdout.writeln('  ${cfg.name}__${c.label}');
    }
  }
  return 0;
}
