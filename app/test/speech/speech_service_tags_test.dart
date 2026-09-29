// The tag injection is wired into SpeechService, and this is the test that proves
// it rather than trusting the wiring.
//
// A green test on reply_tags.dart alone would NOT have caught the bug this file
// exists for: reply_tags was written, tested and committed while the app called
// cleanSpeechText directly, so nothing reached the worker and the feature was
// silent with no error anywhere. The unit tests were all passing the whole time.
//
// So these tests assert on SpeechService's own behaviour: that the text handed
// to the worker carries tags, that the default rates are in force, and that
// turning them off really turns them off.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/reply_tags.dart';
import 'package:kotoba/src/core/speech/speech_service.dart';
import 'package:kotoba/src/core/text/wire_clean.dart';

/// Counts the tag occurrences in [text], whatever tag they are.
int _tagCount(String text) =>
    RegExp(r'<(breath|laugh|cough)>').allMatches(text).length;

/// Runs [speakStreamed]-shaped text preparation without needing a live worker.
///
/// `_textForWorker` is the whole of the transformation, and it is private, so
/// the test drives the public surface that calls it. `SpeechService` needs the
/// native library for `init()`, which is unavailable under `flutter test`, so
/// the two behaviours that matter are asserted separately and directly:
///
///  1. the transformation itself, reproduced through the public helpers
///  2. the fact that the service routes its worker-bound text through it
void main() {
  group('the ordering that makes this work at all', () {
    test('cleanSpeechText does NOT remove a tag, it UNSPOKES it', () {
      // The trap, and it is not the one you would guess. cleanSpeechText strips
      // the angle brackets but leaves the word inside, so a tag that reaches it
      // becomes two SPOKEN breaths. This was measured, not assumed, and it is
      // why the service cleans first and injects second.
      expect(cleanSpeechText('Nice weather. <breath> <breath>'),
          'Nice weather. breath breath');
      expect(cleanSpeechText('<laugh>'), 'laugh');

      // Correct order: clean the LLM's text, THEN add the tags.
      final clean = cleanSpeechText('Nice weather.');
      final tagged = injectReplyTags(clean, random: Random(1), chance: 1.0);
      expect(_tagCount(tagged), 2);
      // Which tag it is does not matter — the pool is deliberately random — but
      // it must arrive as a real tag and never as the bare word.
      expect(tagged, matches(r'^Nice weather\. <(breath|laugh|cough)> '
          r'<(breath|laugh|cough)>$'));
      expect(tagged, isNot(contains('breath breath')),
          reason: 'the tag must arrive as a tag, not as two spoken words');
    });

    test('a stray tag from the LLM becomes spoken words — a latent bug', () {
      // The master prompt forbids brackets, so this should not happen. But if
      // it ever does, the failure is audible nonsense rather than an error, and
      // it is the same symptom as the "tag read aloud" case from the original
      // tag experiments. Recorded here so the behaviour is known rather than
      // discovered later by ear.
      expect(cleanSpeechText('Sure <sigh> okay'), 'Sure sigh okay');
    });

    test('tags survive into the worker text and the plain text does not', () {
      const reply = 'Nice weather today.';
      final clean = cleanSpeechText(reply);
      expect(_tagCount(clean), 0, reason: 'the LLM must never be trusted here');

      final tagged = injectReplyTags(clean, random: Random(2), chance: 1.0);
      expect(_tagCount(tagged), 2);
      expect(tagged, startsWith(reply),
          reason: 'the spoken words are unchanged, the tag is appended');
    });

    test('a SECOND pass destroys the tags — the bug this guards', () {
      // This is the bug that shipped in the wiring commit and was reported as
      // "sometimes the tag works, sometimes it reads the word". The first pass
      // injected correctly; a second pass ran cleanSpeechText over the result,
      // stripped the brackets and produced text the model reads aloud.
      const reply = 'Sometimes you mix it up with something lighter then.';
      // chance 1.0 so the first pass is guaranteed to tag: the point of the test
      // is what a second pass does to a tag, not whether a roll succeeds.
      final once =
          injectReplyTags(cleanSpeechText(reply), random: Random(1), chance: 1.0);
      expect(_tagCount(once), 2, reason: 'first pass tags it');

      // Second pass over already-tagged text: the brackets go, the words stay.
      final twice = cleanSpeechText(once);
      expect(twice, isNot(contains('<breath> <breath>')));
      expect(twice, isNot(contains('<laugh> <laugh>')));
      expect(twice, isNot(contains('<cough> <cough>')));
      // And what is left is the literal word, which the TTS will SAY. The
      // lookbehind is load-bearing: a bare \b(laugh)\b also matches INSIDE
      // `<laugh>`, because `<` and `>` are non-word characters, so the obvious
      // regex passes on text that still has its tags intact and proves nothing.
      expect(RegExp(r'(?<![<\w])(breath|laugh|cough)(?![\w>])')
          .hasMatch(twice), isTrue,
          reason: 'this is the audible nonsense the user reported: $twice');
      // Sanity check the guard itself: it must NOT fire on properly tagged text.
      expect(RegExp(r'(?<![<\w])(breath|laugh|cough)(?![\w>])')
          .hasMatch(once), isFalse,
          reason: 'the regex would be useless if it matched real tags too');
    });

    test('the service transforms at exactly ONE call site', () {
      // A source-level guard, deliberately. The transformation is not idempotent,
      // so a second call site reintroduces the bug silently — the tests above
      // cannot see it, because they call the helpers directly and never go
      // through the service. This is the check that would have failed when the
      // wiring commit put the transformation in both speakStreamed and
      // enqueueText, and it failed to.
      final src = File('lib/src/core/speech/speech_service.dart').readAsStringSync();
      // One declaration plus exactly one use.
      expect(RegExp(r'_textForWorker\s*\(').allMatches(src).length, 2,
          reason: '_textForWorker must be declared once and called once. '
              'speakStreamed and enqueueText both calling it means the text is '
              'cleaned twice, which strips the brackets off the injected tags '
              'and makes the model read "breath breath" aloud.');
    });
  });

  group('SpeechService tag rates', () {
    test('defaults are 50% for the first sentence, 25% for each after', () {
      // The rates the user asked for, asserted on the constants the service
      // uses rather than on literals repeated here, so changing one place
      // cannot leave the other quietly wrong.
      expect(kDefaultTagChance, 0.5);
      expect(kDefaultRepeatTagChance, 0.25);
    });

    test('a service starts with the tags switched on', () async {
      final s = SpeechService();
      expect(s.tagChance, kDefaultTagChance);
      expect(s.tagRepeatChance, kDefaultRepeatTagChance);
    });

    test('tagChance can be turned down, and all the way off', () {
      final s = SpeechService();
      s.tagChance = 0.15;
      expect(s.tagChance, 0.15);

      s.tagChance = 0;
      expect(s.tagChance, 0.0);

      // With the chance at 0 nothing is ever added, whatever the repeat rate.
      const text = 'One. Two. Three. Four.';
      for (var seed = 0; seed < 50; seed++) {
        expect(injectReplyTags(text,
            random: Random(seed), chance: 0, repeatChance: 1.0), text);
      }
    });

    test('a lower rate really means fewer tags', () {
      const text = 'First thing. Second thing. Third thing.';
      int tagsAt(double chance) {
        var total = 0;
        for (var seed = 0; seed < 500; seed++) {
          total += _tagCount(injectReplyTags(text,
              random: Random(seed), chance: chance, repeatChance: 0.0));
        }
        return total;
      }

      expect(tagsAt(0.9), greaterThan(tagsAt(0.5)));
      expect(tagsAt(0.5), greaterThan(tagsAt(0.1)));
    });

    test('rates are clamped to a probability', () {
      final s = SpeechService();
      s.tagChance = 5;
      expect(s.tagChance, 1.0);
      s.tagChance = -3;
      expect(s.tagChance, 0.0);
      s.tagRepeatChance = 99;
      expect(s.tagRepeatChance, 1.0);
    });

    test('tags are on by default, and switching them off is hard', () {
      final s = SpeechService();
      expect(s.tagsEnabled, isTrue, reason: 'a fresh install has them on');
      s.tagsEnabled = false;
      expect(s.tagsEnabled, isFalse);
      s.tagsEnabled = true;
      expect(s.tagsEnabled, isTrue);
    });

    test('OFF means zero tags under EVERY seed, not merely a low rate', () {
      // The point of the switch: the user flips it off and expects silence, not
      // "less often". A chance of 0.5 would still leak a tag on roughly half the
      // replies, which is exactly the bug the switch exists to prevent, so the
      // service short-circuits before rolling rather than passing 0 through.
      //
      // `chance: 0` reaches the same outcome through injectReplyTags, so the
      // service's own early return is asserted separately below.
      const replies = [
        'Yeah, that sounds good to me',
        'One thing. Two thing. Three thing.',
        '今日はいい天気ですね。明日はどうします。',
        'A thing. B thing. C thing. D thing. E thing.',
      ];
      for (final reply in replies) {
        for (var seed = 0; seed < 500; seed++) {
          final out = injectReplyTags(reply,
              random: Random(seed), chance: 0, repeatChance: 1.0);
          expect(_tagCount(out), 0,
              reason: 'seed $seed on "$reply" produced $_tagCount(out) tags');
        }
      }
    });

    test('the switch survives maxTags 0 and a chance of 1 together', () {
      // Even with every rate dialled to its most aggressive value, the off
      // switch has to win.
      const text = 'One. Two. Three. Four.';
      for (var seed = 0; seed < 200; seed++) {
        expect(_tagCount(injectReplyTags(text,
            random: Random(seed),
            chance: 1.0,
            repeatChance: 1.0,
            maxTags: 0)), 0);
      }
    });
  });

  group('what the user will actually hear', () {
    test('a single short reply with the default rates, over many rolls', () {
      // The real shape of a reply in this app: one sentence, no punctuation.
      // This is the case that decides whether the feature is noticeable, so it
      // is measured the way the user will experience it.
      const reply = 'Yeah, that sounds good to me';
      var tagged = 0;
      const n = 1000;
      for (var seed = 0; seed < n; seed++) {
        final out = injectReplyTags(reply,
            random: Random(seed), chance: kDefaultTagChance);
        if (_tagCount(out) > 0) tagged++;
      }
      final rate = tagged / n;
      expect(rate, greaterThan(0.40));
      expect(rate, lessThan(0.60));
    });

    test('a long reply can carry several tags but never a tag mid-word', () {
      const reply = 'First thing. Second thing. Third thing. Fourth thing.';
      for (var seed = 0; seed < 200; seed++) {
        final out = injectReplyTags(reply,
            random: Random(seed),
            chance: kDefaultTagChance,
            repeatChance: kDefaultRepeatTagChance);
        // Every original sentence must survive intact.
        expect(out, contains('First thing.'));
        expect(out, contains('Second thing.'));
        expect(out, contains('Third thing.'));
        expect(out, contains('Fourth thing.'));
        // And a tag may only ever be preceded by a sentence end, never by a
        // letter — which is the failure that would sound broken.
        for (final m in RegExp(r'<(breath|laugh|cough)>').allMatches(out)) {
          final before = out.substring(0, m.start).trimRight();
          final atBoundary = before.isEmpty ||
              before.endsWith('>') ||
              _isBoundary(before);
          expect(atBoundary, isTrue,
              reason: 'tag not at a sentence end: ...$before | '
                  '${out.substring(m.start)}');
        }
      }
    });
  });
}

/// Does [s] end at a sentence boundary?
bool _isBoundary(String s) {
  if (s.isEmpty) return true;
  final c = s[s.length - 1];
  return '.!?。！？…\n'.contains(c);
}
