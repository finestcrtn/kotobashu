// Dev harness: do Supertonic's expression tags actually DO anything?
//
// This exists BEFORE any change to the master prompt or to `cleanSpeechText`,
// and it deliberately bypasses both. Nothing here removes a tag: the text goes
// straight from this file into `generateWithConfig`, so whatever the model makes
// of `<sigh>` is the model's doing, not the app's.
//
// ---------------------------------------------------------------------------
// WHAT THE DOCS SAY (checked, not guessed)
// ---------------------------------------------------------------------------
// There is NO switch to turn tags on. The tags are not a feature flag, not a
// config key in tts.json (grepped: no mention of laugh/breath/sigh/tag in the
// shipped tts.json), and not a special-token list. They are ordinary characters
// fed to a char-level text encoder, and whether the model does anything with
// them is a property of the weights.
//
// The Supertone org itself (huggingface.co/Supertone/supertonic-3/discussions/6,
// juheon2, 11 May) says so directly:
//
//   "We added tags such as <laugh>, <breath>, and <sigh> ... the tagged data is
//    currently available mostly for Korean, English, and Japanese ... the
//    consistency of the labels is not yet as strong as we would like. Because of
//    that, the model may sometimes ignore the tag ... This is a known limitation
//    of the current Supertonic 3 release."
//
// Three things they say help:
//   1. tags work better in ko / en / ja
//   2. tags work better at the BEGINNING or END of a sentence
//   3. repeating a tag 2-3 times makes the expression more likely
//
// Only THREE tags were ever claimed to be trained: <laugh>, <breath>, <sigh>.
// The README advertises "10 expression tags" but lists only those three, and
// GitHub issue #155 exists precisely because nobody could find the other seven.
// They should not be trusted.
//
// ---------------------------------------------------------------------------
// WHY THE FIRST TEST OF OURS FOUND NOTHING (and why that was our fault)
// ---------------------------------------------------------------------------
// The first version of this harness used 11 tags, each ONCE, each in the MIDDLE
// of a sentence. That is the single worst configuration: a tag the model may not
// know, repeated once, in the position the vendor says is worst. Result: A == C
// for every tag, i.e. the tags did nothing at all. That result was correct and
// it said nothing about the tags that actually work.
//
// `--mode sweep` keeps that experiment, because "the obvious approach does
// nothing" is a useful result. `--mode protocol` (the default) runs the
// configuration the community report found works, on the community's own test
// sentences so the numbers are directly comparable to the published report.
//
// ---------------------------------------------------------------------------
// DURATION IS A REAL SIGNAL HERE, and I was wrong to dismiss it earlier
// ---------------------------------------------------------------------------
// In the first sweep, A and C differed by ~0.15 s, which I called noise and
// discarded. That was right for THAT test, but the community report shows the
// effect is ~+0.35 s per tag occurrence, and a LINEAR ramp with repeat count:
//
//   <laugh>  control 2.17s | start x1 2.58 | x2 2.90 | x3 3.22
//   <sigh>   control 2.63s | start x1 3.00 | x2 3.27 | x3 3.58
//
// So a flat line across x1/x2/x3 means "ignored", and a rising line means the tag
// is reaching the model. Duration cannot tell you whether the tag was PERFORMED
// or SPOKEN ALOUD -- both add time -- but it does separate "did anything" from
// "nothing happened", for free, before anyone listens.
//
// Usage:
//   dart run tool/tag_probe.dart                       # protocol, the 3 known
//   dart run tool/tag_probe.dart --mode probe          # the 7 unproven, x2 only
//   dart run tool/tag_probe.dart --mode solo           # one file per variant
//   dart run tool/tag_probe.dart --mode sweep          # the original 11-tag test
//   dart run tool/tag_probe.dart --tags sigh,laugh     # just those
//   dart run tool/tag_probe.dart --sweep-tags yawn,groan
//   dart run tool/tag_probe.dart --sid 0 --out /tmp/x
//   dart run tool/tag_probe.dart --text "hi <laugh> there" --sweep-tags laugh
//
// ---------------------------------------------------------------------------
// `probe` mode: what the ear actually settled on
// ---------------------------------------------------------------------------
// Listening to the protocol renders, the user found the pattern that the
// duration table could only hint at: exactly TWO tags performs the expression.
// One tag is either silent or read aloud as a word; three starts performing one
// and speaking the rest ("N-1", the same pattern the community report found).
//
//   <breath> <breath> I finally made it to the top of the mountain.  -> strong
//   <breath> <breath> <breath> ...                                    -> bad
//   I finally made it to the top of the mountain. <breath>            -> read aloud
//   I finally made it to the top of the mountain. <breath> <breath>   -> very strong
//
// So --mode probe tests only x2 at the start and x2 at the end, against a
// control. That is three renders per tag instead of seven, which is what makes
// testing seven unproven tags bearable, and it gives each one the best chance
// instead of the configuration most likely to produce a false negative.
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'package:kotoba/src/core/speech/wav.dart';

/// The script from the first sweep, kept verbatim. The configuration the docs
/// describe as worst, so it stays as a control on itself.
const _script = '''Let's see, where did I put that file? <clear-throat> Wow, this manual is incredibly dry. <yawn> Sorry, I barely got any sleep last night. <sigh> Anyway, back to business. <breath>

If we add these two columns together, the total is... <hmm> No, that can't be right. <sniff> Oh great, I think this cold weather is finally getting to me. <cough> Excuse me. <sneeze> Bless me, I guess!

<groan> Wait, do I seriously have to redo this whole project from scratch? No way, this is just ridiculous! <laugh> Alright <throatclear> let's just get it done.''';

/// The sweep's tag -> (sentence, how the name would be spoken aloud).
const _sweepTags = <String, (String sentence, String spoken)>{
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

/// The ONLY three tags Supertone ever confirmed having training data for.
///
/// The test sentences are the community report's own, so a result here can be
/// compared against its published numbers rather than taken on trust.
const _protocolTags = <String, String>{
  'laugh': 'That joke was actually funny.',
  'breath': 'I finally made it to the top of the mountain.',
  'sigh': 'Another meeting added to my calendar.',
};

/// The seven more tags to try under the winning protocol.
///
/// The user found, by ear, that `<tag> <tag>` is the only form that reliably
/// PERFORMS a tag: one is either silent or read aloud, three starts reading the
/// extras. The community report independently found the same N-1 pattern. So the
/// only fair test of an unproven tag is x2 at the start and x2 at the end, plus a
/// control to measure against — not the x1/x2/x3 sweep, which mostly produces
/// the spoken-word failure mode and tells you nothing.
///
/// Sentences are the community report's own where it used one, so results stay
/// comparable. Verdict tags (`sad`, `angry`, `surprise`) get sentences that give
/// the emotion something to attach to.
///
/// RESULTS FROM LISTENING (sid 0, English, one seed each):
///
///   WORKS        `breath`  x2 at start, x2 at end (the end pair was "very strong")
///                `laugh`   x2 at start, x2 at end
///                `cough`   x2 at END only; the start pair did nothing
///                `surprise`  partial — sometimes performed, sometimes read aloud
///   DEAD         `groan` `sad` `sneeze` `throatclear` `yawn` — x2 changes nothing
///
/// `throatclear` is the cautionary one: it produced the LARGEST duration delta
/// of anything measured (+1.73s, bigger than `breath`) and was still dead. The
/// model is clearly doing something with the tag; it is just not a throat clear.
/// That is the argument for treating the ear as the only real judge of whether a
/// tag is performed, and the reason `solo` mode exists for anything marginal.
const _probeTags = <String, String>{
  'cough': 'This room is so dusty.',
  'sneeze': 'Oh, I think I am coming down with something.',
  'yawn': 'I have been awake since four in the morning.',
  'groan': 'I told you this would take all day.',
  'throatclear': 'Before we begin, I have something to say.',
  'sad': 'I never thought it would end like this.',
  'surprise': 'You bought this for me? No way!',
};

/// Everything the harness knows how to test, for `--tags` in probe mode.
const _knownTags = {..._protocolTags, ..._probeTags};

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

  final mode = arg('mode', 'protocol');
  final outDir = arg('out', '/tmp/tag-test');
  final sids = arg('sid', '0')
      .split(',')
      .map((s) => int.tryParse(s.trim()) ?? 0)
      .toList();
  final lang = arg('lang', 'en');
  final text = arg('text', '');

  // A lang the vendor says the tagged data actually covers. en is in the list;
  // this just makes the choice explicit and lets it be varied deliberately.
  // `probe` defaults to the seven unproven tags; the other modes to the three
  // the vendor confirmed. --tags always wins.
  final defaultTags = switch (mode) {
    'probe' || 'solo' => _probeTags.keys,
    _ => _protocolTags.keys,
  };
  final wanted = arg('tags', defaultTags.join(',')).split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final sweepWanted = arg('sweep-tags', _sweepTags.keys.join(',')).split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  final out = Directory(outDir);
  if (out.existsSync()) await out.delete(recursive: true);
  await out.create(recursive: true);
  final listen = Directory(p.join(outDir, 'listen'));
  await listen.create(recursive: true);

  stdout.writeln('mode        : $mode');
  stdout.writeln('lang        : $lang');
  stdout.writeln('voice sid(s): ${sids.join(", ")}');
  stdout.writeln('');
  stdout.writeln('NOTHING strips tags in this harness: text goes straight into');
  stdout.writeln('generateWithConfig. No master prompt, no cleanSpeechText.');
  stdout.writeln('');

  initBindings();
  stdout.writeln('loading models…');
  final tts = _build();
  stdout.writeln('sample rate: ${tts.sampleRate}');
  stdout.writeln('');

  final manifest = StringBuffer();
  manifest.writeln('Supertonic tag test — $outDir   (mode: $mode)');
  manifest.writeln('lang: $lang   voice sid(s): ${sids.join(", ")}');
  manifest.writeln('');

  /// name -> seconds, for the duration table.
  final durations = <String, double>{};

  Future<void> render(String name, String body, {required int maxLen}) async {
    final samples =
        _say(tts, body, sids.first, lang: lang, maxLen: maxLen);
    await File(p.join(outDir, '$name.wav'))
        .writeAsBytes(encodeWav(samples, tts.sampleRate));
    final secs = samples.length / tts.sampleRate;
    durations[name] = secs;
    final r = _rms(samples);
    stdout.writeln('  ${name.padRight(30)}'
        '${secs.toStringAsFixed(2)}s  rms=${r.toStringAsFixed(4)}');
  }

  for (final sid in sids) {
    stdout.writeln('=== voice sid=$sid ===');
    if (mode == 'protocol' || mode == 'probe' || mode == 'solo') {
      // x1/x2/x3 is the full sweep, used to establish the winning form.
      // x2 only, because the user has already established that x2 is the only
      // form that performs a tag, and repeating that work for seven new tags
      // would render 21 files per tag instead of 3 and bury the answer.
      final counts = mode == 'probe' ? [2] : [1, 2, 3];
      for (final tag in wanted) {
        final sentence = _knownTags[tag];
        if (sentence == null) {
          stderr.writeln('! unknown tag "$tag" — known tags: '
              '${_knownTags.keys.join(", ")}');
          continue;
        }
        stdout.writeln('--- <$tag> ---');
        final ctl = '${sid}_${tag}_control';
        await render(ctl, sentence, maxLen: 1000);
        // Start and end. Middle-of-sentence is omitted: it is the position
        // everyone reports as worst, and the first sweep already measured it.
        for (final where in ['start', 'end']) {
          for (final n in counts) {
            final t = List.filled(n, '<$tag>').join(' ');
            final body =
                where == 'start' ? '$t $sentence' : '$sentence $t';
            await render('${sid}_${tag}_${where}x$n', body, maxLen: 1000);
          }
        }
      }
    } else {
      final script = text.isEmpty ? _script : text;
      final tagCount = RegExp(r'<[^>]*>').allMatches(script).length;
      // RegExp, not String.allMatches: the latter searches for the LITERAL
      // string '<>' and would report 0, which reads as "the tags were stripped"
      // when in fact the check itself is wrong.
      final brackets = RegExp('[<>]').allMatches(script).length;
      stdout.writeln('tags in script: $tagCount   brackets: $brackets'
          ' (expect ${tagCount * 2})');
      if (brackets != tagCount * 2) {
        stderr.writeln('WARNING: unbalanced or unexpected brackets');
      }
      stdout.writeln('');

      await render('${sid}_A_full', script, maxLen: 4000);
      await render('${sid}_B_full_control',
          script.replaceAll(RegExp(r'<[^>]*>'), ' '), maxLen: 4000);

      for (final tag in sweepWanted) {
        final e = _sweepTags[tag];
        if (e == null) {
          stderr.writeln('! unknown sweep tag "$tag"');
          continue;
        }
        final (sentence, spoken) = e;
        stdout.writeln('--- <$tag> ---');
        await render('${sid}_A_tag_$tag', sentence, maxLen: 1000);
        await render('${sid}_B_word_$tag',
            sentence.replaceAll('<$tag>', spoken), maxLen: 1000);
        await render('${sid}_C_none_$tag',
            sentence.replaceAll('<$tag>', '.'), maxLen: 1000);
      }
    }
    stdout.writeln('');
  }

  // ---- the duration table, which is the part that needs no ear -------------
  if (mode == 'protocol' || mode == 'probe' || mode == 'solo') {
    stdout.writeln('=== duration vs repeat count (delta from control) ===');
    manifest.writeln("DURATION vs REPEAT COUNT — delta from that tag's control");
    manifest.writeln('A rising line means the tag reaches the model.');
    manifest.writeln('A flat line means it is ignored entirely.');
    manifest.writeln('');
    for (final sid in sids) {
      for (final tag in wanted) {
        if (!_knownTags.containsKey(tag)) continue;
        final base = durations['${sid}_${tag}_control'];
        if (base == null) continue;
        stdout.writeln('  sid$sid <$tag>  control ${base.toStringAsFixed(2)}s');
        manifest.writeln("sid$sid <$tag>  control ${base.toStringAsFixed(2)}s");
        for (final where in ['start', 'end']) {
          final parts = <String>[];
          for (final n in [1, 2, 3]) {
            final s = durations['${sid}_${tag}_${where}x$n'];
            if (s == null) continue;
            final d = s - base;
            parts.add('x$n ${d >= 0 ? "+" : ""}${d.toStringAsFixed(2)}');
            stdout.writeln('      ${'$where x$n'.padRight(12)}'
                '${s.toStringAsFixed(2)}s  (${d >= 0 ? "+" : ""}'
                '${d.toStringAsFixed(2)})');
          }
          manifest.writeln('    ${(where).padRight(10)}${parts.join("   ")}');
        }
      }
    }
    stdout.writeln('');
  }

  // ---- joined listening files, so nobody has to shuffle 19 wavs -----------
  stdout.writeln('=== building joined listening files ===');
  final ffmpeg = Process.runSync('which', ['ffmpeg']);
  if (ffmpeg.exitCode == 0) {
    await File(p.join(outDir, '_gap.wav')).writeAsBytes(
        encodeWav(Float32List((tts.sampleRate * 1.2).round()), tts.sampleRate),
    );
    /// [names] are wav basenames, or the literal `_gap` for a pause.
    Future<void> join(String outName, List<String> names) async {
      // The concat demuxer resolves each `file` line RELATIVE TO THE LIST FILE'S
      // OWN DIRECTORY, so the list is written into outDir (next to the wavs it
      // names) and every entry is a bare basename. Getting this wrong produces
      // `listen/listen/_gap.wav` and then a silently missing output.
      final list = File(p.join(outDir, '_list.txt'));
      final sb = StringBuffer();
      for (final n in names) {
        sb.writeln("file '${n == '_gap' ? '_gap.wav' : '$n.wav'}'");
      }
      await list.writeAsString(sb.toString());
      final r = await Process.run('ffmpeg', [
        '-y', '-v', 'error', '-f', 'concat', '-safe', '0',
        '-i', list.path, '-c', 'copy', p.join(listen.path, outName),
      ]);
      if (r.exitCode != 0) {
        stderr.writeln('! ffmpeg failed for $outName: ${r.stderr}');
        return;
      }
      if (!File(p.join(listen.path, outName)).existsSync()) {
        stderr.writeln('! ffmpeg reported success but $outName is missing');
      }
    }

    if (mode == 'protocol' || mode == 'probe' || mode == 'solo') {
      final counts = switch (mode) { 'probe' => [2], 'solo' => [2], _ => [1, 2, 3] };
      for (final tag in wanted) {
        if (!_knownTags.containsKey(tag)) continue;
        // `solo` writes one file per variant and joins nothing. Judging "did it
        // perform the tag or read it out" from a joined file is unreliable,
        // because the boundary between two clips is not identifiable by ear —
        // a tag spoken at the end of clip N is easy to mistake for something at
        // the start of clip N+1. One file, one variant, no ambiguity.
        if (mode == 'solo') {
          final parts = <String>['${sids.first}_${tag}_control'];
          for (final where in ['start', 'end']) {
            for (final n in counts) {
              parts.add('${sids.first}_${tag}_${where}x$n');
            }
          }
          var copied = 0;
          for (final part in parts) {
            final src = File(p.join(outDir, '$part.wav'));
            if (!src.existsSync()) {
              // A missing source means the render above never ran for this
              // variant. Copying blindly throws PathNotFoundException and loses
              // every file that DID succeed, which is exactly what happened the
              // first time solo mode was wired up.
              stderr.writeln('! no render for $part, skipping');
              continue;
            }
            // The part name is already `<sid>_<tag>_<variant>`; the tag
            // repeats in it, so strip the leading sid and the duplicated tag
            // rather than emitting SOLO_surprise_surprise_control.wav.
            final label = part.split('_').skip(2).join('_');
            await File(p.join(listen.path, '${tag}_$label.wav'))
                .writeAsBytes(await src.readAsBytes());
            copied++;
          }
          stdout.writeln('  listen/${tag}_*.wav  '
              '($copied files, one variant each)');
          continue;
        }
        final parts = <String>['_gap', '${sids.first}_${tag}_control'];
        for (final where in ['start', 'end']) {
          for (final n in counts) {
            parts..add('_gap')..add('${sids.first}_${tag}_${where}x$n');
          }
        }
        await join('PLAY_$tag.wav', parts);
        final order = [
          'control',
          for (final w in ['start', 'end'])
            for (final n in counts) '$w x$n',
        ].join(', then ');
        stdout.writeln("  listen/PLAY_$tag.wav  ($order)");
      }
    } else {
      await join('PLAY_full.wav', ['_gap', '${sids.first}_A_full', '_gap',
        '${sids.first}_B_full_control']);
      for (final tag in sweepWanted) {
        if (!_sweepTags.containsKey(tag)) continue;
        await join('PLAY_tag_$tag.wav', [
          '_gap', '${sids.first}_A_tag_$tag', '_gap',
          '${sids.first}_B_word_$tag', '_gap',
          '${sids.first}_C_none_$tag',
        ]);
      }
    }
    // solo mode never builds a concat list, so these may not exist. Deleting
    // them unconditionally threw and made the run exit 255 AFTER writing every
    // file -- a crash that looked like total failure and wasn't.
    for (final tmp in ['_list.txt', '_gap.wav']) {
      final f = File(p.join(outDir, tmp));
      if (f.existsSync()) await f.delete();
    }
  } else {
    stdout.writeln('  ffmpeg not found — no joined files, individual wavs only');
  }

  tts.free();
  await File(p.join(listen.path, 'MANIFEST.txt'))
      .writeAsString(manifest.toString());
  stdout.writeln('');
  stdout.writeln('wav files + listen/ in $outDir');
  return 0;
}
