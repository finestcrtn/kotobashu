// Does a tag need a SEMANTICALLY MATCHED sentence to be performed?
//
// The evidence that prompted this: every probe that produced a working tag paired
// the tag with a sentence that invites it, and the community report's own
// examples do the same.
//
//   <cough>  "This room is so dusty."                      dust -> cough
//   <breath> "I finally made it to the top of the mountain." exertion -> breath
//   <laugh>  "That joke was actually funny."               joke -> laugh
//
// The repro that followed used a NEUTRAL sentence with a cough — "You know, the
// historical context stuff." — and the tag was completely inert: not performed,
// and not even read aloud. That is the difference between the two experiments,
// and it is the difference this tool exists to settle.
//
// Every variant here uses the SAME text length and the SAME doubled-tag form and
// the same position (end of the single sentence), so the only variable is
// whether the sentence invites the sound.
//
//   dart run tool/tag_semantics.dart --out /tmp/sem
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'package:kotoba/src/core/speech/wav.dart';

/// The probe's knobs, exactly. Changing any of these invalidates the comparison
/// with the earlier results, so they are pinned to what tag_probe.dart used.
const _extra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
  'lang': 'en',
  'max_len': '1000',
};
const _speed = 1.0;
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

/// (sentence, tag, does the sentence invite this sound?)
class _V {
  final String sentence;
  final String? tag; // null = control
  final bool matched;
  final String note;
  const _V(this.sentence, this.tag, this.matched, this.note);
}

const _cases = <_V>[
  // -- the known-good, semantically paired cases --------------------------
  _V('This room is so dusty.', '<cough>', true, 'dust invites a cough'),
  _V('I finally made it to the top of the mountain.', '<breath>', true,
      'exertion invites a breath'),
  _V('That joke was actually funny.', '<laugh>', true, 'joke invites a laugh'),

  // -- the same tags on sentences that invite nothing ---------------------
  _V('This room is so dusty.', '<laugh>', false, 'dust invites no laugh'),
  _V('I finally made it to the top of the mountain.', '<cough>', false,
      'exertion invites no cough'),
  _V('That joke was actually funny.', '<breath>', false,
      'a joke invites no breath'),

  // -- the app's real reply text, each of the three tags ------------------
  _V('You know, the historical context stuff.', '<cough>', false,
      'neutral, no invitation'),
  _V('You know, the historical context stuff.', '<breath>', false,
      'neutral, no invitation'),
  _V('You know, the historical context stuff.', '<laugh>', false,
      'neutral, no invitation'),

  // -- a neutral sentence that DOES invite a breath -----------------------
  _V('Give me a second to think about that.', '<breath>', true,
      'a pause is literally invited'),
  _V('Give me a second to think about that.', '<cough>', false,
      'a pause invites no cough'),
];

Future<int> main(List<String> argv) async {
  final outDir = argv.contains('--out')
      ? argv[argv.indexOf('--out') + 1]
      : '/tmp/sem';
  final out = Directory(outDir);
  if (out.existsSync()) await out.delete(recursive: true);
  await out.create(recursive: true);
  final listen = Directory(p.join(outDir, 'listen'));
  await listen.create(recursive: true);

  initBindings();
  stdout.writeln('loading…');
  final tts = _build();
  // Captured BEFORE tts.free(). Reading `tts.sampleRate` off a freed
  // OfflineTts produced a gap WAV with sample rate 0, which ffprobe could not
  // read and ffmpeg's concat silently dropped — so every joined comparison
  // file lost the tag and contained only the control. A tool that hands over
  // a broken file and calls it a result is worse than one that fails.
  final sr = tts.sampleRate;
  stdout.writeln('');

  final rendered = <String, String>{}; // file key -> text sent
  var n = 0;
  for (final c in _cases) {
    n++;
    final text =
        c.tag == null ? c.sentence : '${c.sentence} ${c.tag} ${c.tag}';

    // The control is the same sentence with no tag, so the only difference the
    // ear hears is the tag itself.
    final ctlText = c.sentence;
    final ctlAudio = tts.generateWithConfig(
      text: ctlText,
      config: OfflineTtsGenerationConfig(
          sid: 0, speed: _speed, numSteps: 8, extra: _extra),
    );
    await File(p.join(outDir, 'raw_ctl_$n.wav'))
        .writeAsBytes(encodeWav(ctlAudio.samples, sr));

    final audio = tts.generateWithConfig(
      text: text,
      config: OfflineTtsGenerationConfig(
          sid: 0, speed: _speed, numSteps: 8, extra: _extra),
    );
    await File(p.join(outDir, 'raw_tag_$n.wav'))
        .writeAsBytes(encodeWav(audio.samples, sr));

    rendered['ctl_$n'] = 'raw_ctl_$n';
    rendered['tag_$n'] = 'raw_tag_$n';

    stdout.writeln('$n. ${c.matched ? "MATCH   " : "NO MATCH"} '
        '${(c.tag ?? "(control)").padRight(10)} ${c.sentence}');
    stdout.writeln('   ${c.note}');
  }
  // tts.free() deliberately comes AFTER the joins now; see the `sr` capture.

  // ---- joined pairs, control then tagged, for the ear -------------------
  await File(p.join(outDir, '_gap.wav')).writeAsBytes(encodeWav(
      Float32List((sr * 1.2).round()), sr));

  /// Joins [keys] (wav basenames, or the literal `gap`) into [outName].
  ///
  /// VERIFIES the result. ffmpeg's exit code is checked AND the output duration
  /// is compared with the sum of the parts, because a failed concat leaves a
  /// partial file that contains only the first input — and a control-only file
  /// is indistinguishable from "the tag did nothing" to anyone listening. That
  /// is not hypothetical: the first version of this tool ignored ffmpeg's exit
  /// code, produced eleven control-only files, and reported them as a valid
  /// experiment. A comparison file that silently lost half its content is worse
  /// than no file at all.
  Future<void> join(String outName, List<String> keys) async {
    final sb = StringBuffer();
    var expected = 0.0;
    for (final k in keys) {
      final wav = k == 'gap' ? '_gap.wav' : '$k.wav';
      sb.writeln("file '$wav'");
      expected += await _duration(File(p.join(outDir, wav)));
    }
    final list = File(p.join(outDir, '_l.txt'));
    await list.writeAsString(sb.toString());
    final out = p.join(listen.path, outName);
    final r = await Process.run('ffmpeg', [
      '-y', '-v', 'error', '-f', 'concat', '-safe', '0',
      '-i', list.path, '-c', 'copy', out,
    ]);
    if (r.exitCode != 0) {
      throw StateError('ffmpeg failed for $outName: ${r.stderr}');
    }
    if (!File(out).existsSync()) {
      throw StateError('ffmpeg reported success but $outName is missing');
    }
    final got = await _duration(File(out));
    if ((got - expected).abs() > 0.25) {
      throw StateError('$outName is ${got.toStringAsFixed(2)}s but its parts '
          'total ${expected.toStringAsFixed(2)}s — a join lost content, and a '
          'truncated comparison file is worse than none.');
    }
  }

  for (var i = 0; i < _cases.length; i++) {
    final k = i + 1;
    await join('${k.toString().padLeft(2, '0')}.wav',
        ['raw_ctl_$k', 'gap', 'raw_tag_$k']);
  }
  for (final f in ['_l.txt', '_gap.wav']) {
    final file = File(p.join(outDir, f));
    if (file.existsSync()) file.deleteSync();
  }
  tts.free();

  stdout.writeln('');
  stdout.writeln('listen/NN.wav — control first, then the tagged version.');
  for (var i = 0; i < _cases.length; i++) {
    final c = _cases[i];
    stdout.writeln('  ${(i + 1).toString().padLeft(2, '0')}. '
        '${c.matched ? "MATCH" : "nomatch"}  '
        '${(c.tag ?? "control").padRight(10)} ${c.sentence}');
  }
  return 0;
}

/// Duration of [f] in seconds, or 0.0 if unreadable.
Future<double> _duration(File f) async {
  if (!f.existsSync()) return 0.0;
  final r = await Process.run('ffprobe', [
    '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0',
    f.path,
  ]);
  return double.tryParse('${r.stdout}'.trim()) ?? 0.0;
}
