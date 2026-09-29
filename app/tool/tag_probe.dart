// Dev harness: do Supertonic's expression tags actually DO anything?
//
// This exists BEFORE any change to the master prompt or to `cleanSpeechText`,
// and it deliberately bypasses both. Nothing here removes a tag: the text goes
// straight from this file into `generateWithConfig`, so whatever the model makes
// of `<sigh>` is the model's doing, not the app's.
//
// The judgement is by ear, so the harness is built to make listening easy
// rather than to produce a single verdict. For every tag it renders three
// versions of the SAME sentence:
//
//   A_<tag>_<name>   the sentence with <sigh> in it
//   B_word_<name>    the sentence with the literal word "sigh" in it
//   C_none_<name>    the sentence with nothing in it
//
// A single tagged render cannot distinguish the three interesting outcomes. The
// word version is what makes them separable:
//
//   A sounds like B  -> the tag is being SPOKEN as a word. The failure mode
//                       that matters, and the one a prompt change cannot fix.
//   A sounds like C  -> the tag is silently DROPPED. A prompt or a cleaner
//                       change might be able to help, by getting the model to
//                       actually emit the token it was given.
//   A is neither    -> the tag is PERFORMED. Then it is worth keeping, and the
//                       master prompt and cleanSpeechText both need to stop
//                       destroying it.
//
// `<clear-throat>` and `<throatclear>` are two spellings of the same idea, on
// purpose. If one works and the other does not, the model is matching an exact
// token rather than a general notion of a throat-clearing sound, and the
// spelling in use has to match the model's training data exactly.
//
// Usage:
//   dart run tool/tag_probe.dart --out /tmp/tag-test
//   dart run tool/tag_probe.dart --out /tmp/tag-test --sid 0,6
//   dart run tool/tag_probe.dart --out /tmp/tag-test --text "hello <laugh> bye"
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'package:kotoba/src/core/speech/wav.dart';

/// The script, verbatim. Kept as one literal, not assembled, so what is sent is
/// exactly what is written.
const _script = '''Let's see, where did I put that file? <clear-throat> Wow, this manual is incredibly dry. <yawn> Sorry, I barely got any sleep last night. <sigh> Anyway, back to business. <breath>

If we add these two columns together, the total is... <hmm> No, that can't be right. <sniff> Oh great, I think this cold weather is finally getting to me. <cough> Excuse me. <sneeze> Bless me, I guess!

<groan> Wait, do I seriously have to redo this whole project from scratch? No way, this is just ridiculous! <laugh> Alright <throatclear> let's just get it done.''';

/// Each tag, a sentence that gives it something to act on, and how the tag's
/// name would be SPOKEN if the model were reading it out as a word.
///
/// The middle field is not a guess: `<clear-throat>` said aloud is "clear
/// throat", and if the model is reading the tag as text that is exactly the
/// noise to listen for.
const _perTag = <String, (String sentence, String spoken)>{
  'clear-throat': (
    "Let's see, where did I put that file? <clear-throat> Wow, this manual is incredibly dry.",
    'clear throat',
  ),
  'yawn': (
    'Sorry, I barely got any sleep last night. <yawn> Anyway, back to business.',
    'yawn',
  ),
  'sigh': (
    'It has been one of those days. <sigh> Anyway, back to business.',
    'sigh',
  ),
  'breath': (
    'Let me try that once more for you. <breath> Is that better?',
    'breath',
  ),
  'hmm': (
    "If we add these two columns together, the total is... <hmm> No, that can't be right.",
    'hmm',
  ),
  'sniff': (
    'Oh great, I think this cold weather is finally getting to me. <sniff> It smells like rain in here.',
    'sniff',
  ),
  'cough': (
    'Excuse me. <cough> Sorry about that. Could you say that again?',
    'cough',
  ),
  'sneeze': (
    'Excuse me. <sneeze> Bless me, I guess!',
    'sneeze',
  ),
  'groan': (
    'Wait, do I seriously have to redo this whole project from scratch? <groan> No way, this is ridiculous.',
    'groan',
  ),
  'laugh': (
    "That's the funniest thing I've heard all week. <laugh> I can't believe it.",
    'laugh',
  ),
  'throatclear': (
    "Alright, let's just get it done. <throatclear> One more time from the top.",
    'throat clear',
  ),
};

/// The same words with every tag deleted — the control for [ _script ].
final _control = _script.replaceAll(RegExp(r'<[^>]*>'), ' ');

/// A tag-free line of comparable length, for reference.
const _plain = "Let's see, where did I put that file? Wow, this manual is incredibly dry. "
    "Sorry, I barely got any sleep last night. Anyway, back to business. "
    "If we add these two columns together, the total is... No, that can't be right. "
    "Oh great, I think this cold weather is finally getting to me. Excuse me. Bless me, I guess!";

/// The shipped generation knobs, so what is heard is what the app would produce.
const _extra = {
  'seed': 20260828,
  'temperature': 0.7,
  'top_k': 50,
  'top_p': 0.9,
};

const _modelDir = 'assets/models/supertonic';

OfflineTts _build() {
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
          voiceStyle: p.join(d, 'voice.bin'),
        ),
        numThreads: 8,
      ),
    ),
  );
}

Float32List _say(
  OfflineTts tts,
  String text,
  int sid, {
  required String lang,
  required int maxLen,
}) {
  final audio = tts.generateWithConfig(
    text: text,
    config: OfflineTtsGenerationConfig(
      sid: sid,
      speed: 1.0,
      numSteps: 8,
      extra: {..._extra, 'lang': lang, 'max_len': maxLen},
    ),
  );
  return audio.samples;
}

/// RMS, as a cheap "did it produce audio at all" check.
double _rms(Float32List s) {
  if (s.isEmpty) return 0;
  var sum = 0.0;
  for (final v in s) {
    sum += v * v;
  }
  return sum / s.length;
}

Future<int> main(List<String> argv) async {
  String arg(String name, String fallback) {
    for (var i = 0; i < argv.length; i++) {
      if (argv[i] == '--$name' && i + 1 < argv.length) return argv[i + 1];
    }
    return fallback;
  }

  final outDir = arg('out', '/tmp/tag-test');
  final sids = arg('sid', '0')
      .split(',')
      .map((s) => int.tryParse(s.trim()) ?? 0)
      .toList();
  final lang = arg('lang', 'en');
  final text = arg('text', '');

  final out = Directory(outDir);
  if (out.existsSync()) await out.delete(recursive: true);
  await out.create(recursive: true);

  // --- prove nothing upstream ate the tags --------------------------------
  final script = text.isEmpty ? _script : text;
  final tagCount = RegExp(r'<[^>]*>').allMatches(script).length;
  // RegExp, not String.allMatches: the latter searches for the LITERAL string
  // '<>' and would report 0, which looks like "the tags were stripped" when in
  // fact the check itself is wrong.
  final brackets = RegExp('[<>]').allMatches(script).length;
  stdout.writeln('text length : ${script.length} chars');
  stdout.writeln('tags found  : $tagCount');
  stdout.writeln('< and >     : $brackets  (expect ${tagCount * 2})');
  if (brackets != tagCount * 2) {
    stderr.writeln('WARNING: unbalanced or unexpected brackets — check the input');
  }
  stdout.writeln('lang        : $lang');
  stdout.writeln('');
  stdout.writeln('NOTHING strips these tags in this harness: the text goes');
  stdout.writeln('straight into generateWithConfig, with no master prompt and no');
  stdout.writeln('cleanSpeechText. If a tag is spoken as a word, that is the');
  stdout.writeln('model, not the app.');
  stdout.writeln('');

  initBindings();
  stdout.writeln('loading models…');
  final tts = _build();
  stdout.writeln('sample rate: ${tts.sampleRate}');
  stdout.writeln('');

  // Every file written, so the folder explains itself without this tool.
  final manifest = StringBuffer();
  manifest.writeln('Supertonic tag test — $outDir');
  manifest.writeln('voice sid(s): ${sids.join(", ")}   lang: $lang');
  manifest.writeln('');
  manifest.writeln('THE TEST: for each tag, listen to A, B and C in order.');
  manifest.writeln('  A = the sentence with <tag> in it');
  manifest.writeln('  B = the sentence with the word "x" spoken instead');
  manifest.writeln('  C = the sentence with nothing in it');
  manifest.writeln('');
  manifest.writeln('  A == B  ->  the tag is read out as a word');
  manifest.writeln('  A == C  ->  the tag is silently dropped');
  manifest.writeln('  A unlike both  ->  the tag is actually performed');
  manifest.writeln('');

  void record(String file, Float32List samples) {
    final secs = samples.length / tts.sampleRate;
    final r = _rms(samples);
    stdout.writeln('  ${file.padRight(24)}'
        '${secs.toStringAsFixed(2)}s  rms=${r.toStringAsFixed(4)}');
    manifest.writeln('  ${file.padRight(24)}'
        '${secs.toStringAsFixed(2)}s');
  }

  Future<void> write(String file, Float32List samples) async {
    await File(p.join(outDir, '$file.wav'))
        .writeAsBytes(encodeWav(samples, tts.sampleRate));
    record(file, samples);
  }

  for (final sid in sids) {
    stdout.writeln('=== voice sid=$sid ===');
    // Raised so the script is ONE utterance. The default is 300 characters for
    // English, which would chop the script mid-tag and make a tag's failure
    // ambiguous.
    const maxLen = 4000;

    // The whole-script pair: identical words, tags present vs removed.
    await write('${sid}_A_full', _say(tts, script, sid, lang: lang, maxLen: maxLen));
    await write('${sid}_B_full_control',
        _say(tts, _control, sid, lang: lang, maxLen: maxLen));
    await write('${sid}_C_full_plain',
        _say(tts, _plain, sid, lang: lang, maxLen: maxLen));

    for (final entry in _perTag.entries) {
      final (sentence, spoken) = entry.value;
      final tag = '<${entry.key}>';
      stdout.writeln('  --- ${entry.key} ---');
      // A: the tag as written.
      await write('${sid}_A_tag_${entry.key}',
          _say(tts, sentence, sid, lang: lang, maxLen: 1000));
      // B: the same slot filled with the words the tag spells.
      await write('${sid}_B_word_${entry.key}',
          _say(tts, sentence.replaceAll(tag, spoken), sid,
              lang: lang, maxLen: 1000));
      // C: the same slot left empty.
      await write('${sid}_C_none_${entry.key}',
          _say(tts, sentence.replaceAll(tag, '.'), sid,
              lang: lang, maxLen: 1000));
      manifest.writeln('');
      manifest.writeln('<${entry.key}>');
      manifest.writeln('  sentence: $sentence');
      manifest.writeln('  B says the word(s) "$spoken" instead');
    }
    stdout.writeln('');
  }

  tts.free();
  await File(p.join(outDir, 'MANIFEST.txt')).writeAsString(manifest.toString());
  stdout.writeln('wrote ${sids.length * (3 + _perTag.length * 3)} wavs + MANIFEST.txt to $outDir');
  stdout.writeln('');
  stdout.writeln('Start here: the three *_A_full / _B_full_control / _C_full_plain');
  stdout.writeln('files for the whole script, then any *_A_tag_* against its');
  stdout.writeln('own _B_word_* and _C_none_* pair.');
  return 0;
}
