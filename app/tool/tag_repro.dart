// Reproduce the app's own failing line under controlled variations, to find out
// WHY the tag is read as a word instead of performed.
//
// The app's text on 2026-09-29 22:21:14 was, verbatim from the log:
//
//   なんで？I just think it goes with reading those kinds of books.
//   <cough> <cough> You know, the historical context stuff. <cough> <cough>
//
// and the model read "cough cough" aloud twice. Two variables were never
// isolated, so this isolates them:
//
//   POSITION   every probe that produced a WORKING tag put it at the very start
//              or the very end of the text. The app also tags INTERNAL sentence
//              boundaries, which was never tested. This is the leading suspect.
//   CONFIG     tool/tag_probe.dart, which recorded the working clips, passes
//              `lang` and `max_len` in `extra`. The app's _generationExtra
//              passes neither, so sherpa's defaults apply (lang "en", max_len
//              300 for English). A reply longer than max_len is CHUNKED, and a
//              chunk boundary landing near a tag may swallow it.
//
// Each variant is rendered with the app's seed and knobs, and the duration
// delta against a control is printed: a tag the model acts on costs roughly
// +0.35s per occurrence, a tag it ignores costs ~0. That is a cheap way to see
// which variants reach the model at all before anyone listens.
//
//   dart run tool/tag_repro.dart --out /tmp/repro
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'package:kotoba/src/core/speech/wav.dart';

/// The reply exactly as the app produced it, split at its real sentence
/// boundary so the variants can put the tag in different places without also
/// changing the amount of text. Getting this wrong the first time duplicated
/// the second sentence, which added ~3s of speech and made every delta look
/// like a strong effect.
const _s1 = 'I just think it goes with reading those kinds of books.';
const _s2 = 'You know, the historical context stuff.';
const _jaPrefix = 'なんで？';
const _tag = '<cough> <cough>';

/// The knobs the app ships. Note: no `lang`, no `max_len`.
const _appExtra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
};

const _d = 'assets/models/supertonic';

OfflineTts _build() {
  final d = _d;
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
          voiceStyle: p.join(d, 'voice.bin'),
        ),
        numThreads: 8,
      ),
    ),
  );
}

Future<int> main(List<String> argv) async {
  final outDir =
      argv.contains('--out') ? argv[argv.indexOf('--out') + 1] : '/tmp/repro';
  final out = Directory(outDir);
  if (out.existsSync()) await out.delete(recursive: true);
  await out.create(recursive: true);
  final listen = Directory(p.join(outDir, 'listen'));
  await listen.create(recursive: true);

  const tag = _tag;

  // name -> (text, extra override, speed). Every variant contains the SAME two
  // sentences, so the only thing that changes is where the tag sits, whether the
  // Japanese opener is present, the generation config, and the SPEED.
  //
  // Speed is here because it is the one real difference between this tool and the
  // app. Every probe that produced a WORKING tag used speed 1.0; the app passes
  // `_activeSpeed`, whose default is 0.9 from the settings slider. That was
  // missed in the first round of this repro, which is why the "app exact" render
  // did not reproduce what the app does.
  final variants = <String, (String, Map<String, String>?, double)>{
    // 1. What the app actually sends: speed 0.9, tags mid + end.
    '1_app_speed09': ('$_jaPrefix$_s1 $tag $_s2 $tag', null, 0.9),
    // 2. Speed isolated: the probe's speed 1.0, same text and placement.
    '2_speed10': ('$_jaPrefix$_s1 $tag $_s2 $tag', null, 1.0),
    // 3. Speed 0.9 with a single tag at the very end.
    '3_speed09_end': ('$_jaPrefix$_s1 $_s2 $tag', null, 0.9),
    // 4. Speed 1.0 with a single tag at the very end — the configuration that
    //    is known to have produced a working cough in the original probes.
    '4_speed10_end': ('$_jaPrefix$_s1 $_s2 $tag', null, 1.0),
    // 5. The original winning case, verbatim, at the app's speed: a short
    //    English-only line with the tag at the very end. This is the control
    //    that proves the harness can still make a tag work at all.
    '5_known_good_speed09': ('$_s2 $tag', null, 0.9),
    // 6. Same known-good case at speed 1.0.
    '6_known_good_speed10': ('$_s2 $tag', null, 1.0),
    // 7 and 8 are controls, one per base text. Comparing a short line against
    // the long control's duration produced a -4s "effect", which is nonsense:
    // the deltas are only meaningful WITHIN a group sharing a base text.
    '7_control_long': ('$_jaPrefix$_s1 $_s2', null, 0.9),
    '8_control_short': (_s2, null, 0.9),
  };

  // Which control each variant shares a base text with.
  const baseOf = {
    '1_app_speed09': '7_control_long',
    '2_speed10': '7_control_long',
    '3_speed09_end': '7_control_long',
    '4_speed10_end': '7_control_long',
    '5_known_good_speed09': '8_control_short',
    '6_known_good_speed10': '8_control_short',
  };

  initBindings();
  stdout.writeln('loading…');
  final tts = _build();
  stdout.writeln('');

  final durations = <String, double>{};
  for (final e in variants.entries) {
    final (text, override, speed) = e.value;
    final audio = tts.generateWithConfig(
      text: text,
      config: OfflineTtsGenerationConfig(
        sid: 0,
        speed: speed,
        numSteps: 8,
        extra: {..._appExtra, ...?override},
      ),
    );
    await File(p.join(outDir, '${e.key}.wav'))
        .writeAsBytes(encodeWav(audio.samples, tts.sampleRate));
    durations[e.key] = audio.samples.length / tts.sampleRate;
    stdout.writeln('${e.key.padRight(24)}'
        '${durations[e.key]!.toStringAsFixed(2)}s  '
        'speed=$speed  $text');
  }
  tts.free();

  stdout.writeln('');
  stdout.writeln('=== duration, grouped by base text ===');
  stdout.writeln('');
  stdout.writeln('THIS IS NOT EVIDENCE OF A PERFORMED TAG. The model reading the');
  stdout.writeln('word "cough" out loud adds just as much time as actually');
  stdout.writeln('coughing, so a large delta can be the failure mode rather than');
  stdout.writeln('the success. Only the ear can tell them apart. Printed here');
  stdout.writeln('purely so a variant that produced no audio at all is visible.');
  stdout.writeln('');
  for (final group in const [
    ['7_control_long', '1_app_speed09', '2_speed10', '3_speed09_end',
      '4_speed10_end'],
    ['8_control_short', '5_known_good_speed09', '6_known_good_speed10'],
  ]) {
    final ctl = group.first;
    final base = durations[ctl]!;
    stdout.writeln('base text of $ctl (${base.toStringAsFixed(2)}s):');
    for (final k in group.skip(1)) {
      final d = durations[k]! - base;
      stdout.writeln('  ${k.padRight(24)}${d >= 0 ? "+" : ""}'
          '${d.toStringAsFixed(2)}s');
    }
    stdout.writeln('');
  }
  // keep _baseOf referenced so the map documents intent and cannot rot
  assert(baseOf.length == 6);

  // Joined files, so each variant can be compared against the control by ear.
  await File(p.join(outDir, '_gap.wav')).writeAsBytes(encodeWav(
      Float32List((tts.sampleRate * 1.2).round()), tts.sampleRate));
  Future<void> join(String name, List<String> keys) async {
    final sb = StringBuffer();
    for (final k in keys) {
      sb.writeln("file '${k == 'gap' ? '_gap.wav' : '$k.wav'}'");
    }
    await File(p.join(outDir, '_l.txt')).writeAsString(sb.toString());
    await Process.run('ffmpeg', [
      '-y', '-v', 'error', '-f', 'concat', '-safe', '0',
      '-i', p.join(outDir, '_l.txt'), '-c', 'copy', p.join(listen.path, name),
    ]);
  }

  await join('A_app_speed09_mid_and_end.wav', ['7_control_long', 'gap', '1_app_speed09']);
  await join('B_speed10_mid_and_end.wav', ['7_control_long', 'gap', '2_speed10']);
  await join('C_speed09_end_only.wav', ['7_control_long', 'gap', '3_speed09_end']);
  await join('D_speed10_end_only.wav', ['7_control_long', 'gap', '4_speed10_end']);
  await join('E_known_good_speed09.wav',
      ['8_control_short', 'gap', '5_known_good_speed09']);
  await join('F_known_good_speed10.wav',
      ['8_control_short', 'gap', '6_known_good_speed10']);
  for (final f in ['_l.txt', '_gap.wav']) {
    final file = File(p.join(outDir, f));
    if (file.existsSync()) file.deleteSync();
  }

  stdout.writeln('');
  stdout.writeln('listen/ — each file is the control, then ONE variant:');
  stdout.writeln('  A  speed 0.9, tags mid + end   <- what the app sends');
  stdout.writeln('  B  speed 1.0, tags mid + end   <- what the probe sent');
  stdout.writeln('  C  speed 0.9, tag at the end');
  stdout.writeln('  D  speed 1.0, tag at the end');
  stdout.writeln('  E  known-good short line at speed 0.9');
  stdout.writeln('  F  known-good short line at speed 1.0');
  stdout.writeln('');
  stdout.writeln('E and F are the same line that worked in the original probes.');
  stdout.writeln('If E is silent, speed 0.9 is what breaks tags, and that is a');
  stdout.writeln('settings default to change rather than a prompt or parser fix.');
  return 0;
}
