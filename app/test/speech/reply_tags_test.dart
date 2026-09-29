// Tests for the sentence splitter and the tag injector.
//
// The splitter is tested against hand-computed expected values: for every case
// the correct answer is known before the code runs, so a wrong count or a wrong
// offset is a failure rather than something to eyeball. That matters because the
// whole feature rests on "the tag goes at the end of a sentence" — a splitter
// that is off by one character puts the tag mid-word, which sounds broken and
// does not throw.
//
// The injector is tested with a seeded Random so the exact placements are
// assertable, and separately for its probability behaviour, which is the part
// the user asked to be able to dial down.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/reply_tags.dart';

/// Counts how many of [tag] appear in [text].
int countTag(String text, String tag) => tag.allMatches(text).length;

void main() {
  group('splitSentences — plain English', () {
    test('one sentence without punctuation still yields one span', () {
      final s = splitSentences('That is exactly what I meant');
      expect(s, hasLength(1));
      expect(s.single.text, 'That is exactly what I meant');
      expect(s.single.end, 'That is exactly what I meant'.length);
    });

    test('two sentences split at the period', () {
      const text = 'That is what I meant. Do you agree';
      final s = splitSentences(text);
      expect(s, hasLength(2));
      expect(s[0].text, 'That is what I meant.');
      // The span stops BEFORE the space, and that is deliberate: the space is
      // left in the text so an inserted tag ends up with a separator on both
      // sides — `meant. <tag> <tag> Do you`.
      expect(text.substring(s[0].end), ' Do you agree');
      expect(s[1].text, 'Do you agree');
    });

    test('three sentences with question and exclamation marks', () {
      final s = splitSentences('Really? Yes! Fine.');
      expect(s.map((x) => x.text).toList(), ['Really?', 'Yes!', 'Fine.']);
    });

    test('a trailing sentence with no terminator is kept', () {
      final s = splitSentences('One. Two. Three');
      expect(s, hasLength(3));
      expect(s.last.text, 'Three');
      // The last span ends at the very end of the text.
      expect(s.last.end, 'One. Two. Three'.length);
    });

    test('span ends are strictly increasing and inside the text', () {
      const text = 'A. B. C. D';
      final s = splitSentences(text);
      for (var i = 0; i < s.length; i++) {
        expect(s[i].end, lessThanOrEqualTo(text.length));
        expect(s[i].end, greaterThan(0));
        if (i > 0) expect(s[i].end, greaterThan(s[i - 1].end));
      }
    });
  });

  group('splitSentences — things that look like terminators but are not', () {
    test('a decimal is not a sentence end', () {
      final s = splitSentences('It costs 3.50 dollars');
      expect(s, hasLength(1));
      expect(s.single.text, 'It costs 3.50 dollars');
    });

    test('a version number is not a sentence end', () {
      final s = splitSentences('I am on v1.13.6 right now');
      expect(s, hasLength(1));
    });

    test('a title with an initial is not a sentence end', () {
      final s = splitSentences('A. B. C. is the pattern');
      expect(s, hasLength(1));
    });

    test('a known abbreviation does not end a sentence', () {
      expect(splitSentences('Ask Dr. smith about it'), hasLength(1));
      expect(splitSentences('Buy milk, eggs, etc. and flour'), hasLength(1));
    });

    test('an ellipsis is ONE boundary, not three', () {
      final s = splitSentences('Wait... what now');
      expect(s, hasLength(2));
      expect(s[0].text, 'Wait...');
    });

    test('a full-width ellipsis is one boundary', () {
      final s = splitSentences('うーん…… それで');
      expect(s, hasLength(2));
    });

    test('a period after a lowercase letter does not end a sentence', () {
      // The app lower-cases nothing, but a mid-sentence dot after a lowercase
      // word is an abbreviation or a file name, not a boundary.
      final s = splitSentences('Open the file config.yaml first');
      expect(s, hasLength(1));
    });
  });

  group('splitSentences — other languages', () {
    test('Japanese ideographic full stop', () {
      final s = splitSentences('今日はいい天気ですね。明日はどうします');
      expect(s, hasLength(2));
      expect(s[0].text, '今日はいい天気ですね。');
      expect(s.last.text, '明日はどうします');
    });

    test('Japanese with a question mark and full-width brackets', () {
      final s = splitSentences('本当に！？ そうavidです');
      expect(s.first.text, '本当に！？');
    });

    test('Korean sentences end in a full stop', () {
      final s = splitSentences('오늘 날씨가 좋네요. 내일도 좋을까요');
      expect(s, hasLength(2));
      expect(s[0].text, '오늘 날씨가 좋네요.');
    });

    test('a newline is a hard boundary even with no punctuation', () {
      final s = splitSentences('first line here\nsecond line here');
      expect(s, hasLength(2));
      expect(s[0].text, 'first line here');
      expect(s.last.text, 'second line here');
    });

    test('a quoted sentence boundary is found past closing marks', () {
      final s = splitSentences('He said "That is fine." Then he left');
      expect(s, hasLength(2));
      // The tag must land after the closing quote, not before it, and the
      // space must be preserved so the tag has a separator on both sides.
      final tagged = s.first;
      expect('He said "That is fine." Then he left'.substring(tagged.end),
          ' Then he left');
    });

    test('mixed scripts in one reply', () {
      final s = splitSentences('Sure! では、続けます。 Ok?');
      expect(s, hasLength(3));
    });
  });

  group('splitSentences — degenerate input', () {
    test('empty and whitespace-only text yield no sentences', () {
      expect(splitSentences(''), isEmpty);
      expect(splitSentences('   '), isEmpty);
      expect(splitSentences('\n\n'), isEmpty);
    });

    test('a run of terminators does not produce empty sentences', () {
      final s = splitSentences('Wait... Really?! Yes.');
      expect(s.map((x) => x.text).toList(), ['Wait...', 'Really?!', 'Yes.']);
    });

    test('leading punctuation does not produce an empty first sentence', () {
      final s = splitSentences('...hello there');
      expect(s, hasLength(1));
      // The leading ellipsis is punctuation with nothing speakable in it, so it
      // is skipped as a boundary rather than becoming a sentence of its own —
      // which would have put a tag after a bare `...`.
      expect(s.single.text, 'hello there');
      expect(s.single.text, contains('hello there'));
    });
  });

  group('injectReplyTags — placement', () {
    test('a tag lands at the end of a sentence, after the punctuation', () {
      const text = 'That is what I meant. Do you agree';
      final out = injectReplyTags(text,
          random: Random(1), chance: 1.0, repeatChance: 0.0);
      // Exactly one tag, and it is inside the FIRST sentence's ending, before
      // the second sentence — never appended to the end of the whole reply.
      // Doubled: one tag is silent or read aloud, two is the only form that
      // performs. So a single placed tag is TWO occurrences.
      expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
          countTag(out, '<cough>'), 2);
      // The LAST tag, because the tag is doubled and the sentence has to be
      // followed by the space and the next sentence, not by a second tag.
      final tags = RegExp(r'<(breath|laugh|cough)>').allMatches(out).toList();
      expect(tags, hasLength(2));
      expect(tags[0].group(0), tags[1].group(0));
      expect(out.substring(0, tags.first.start),
          contains('That is what I meant.'));
      expect(out.substring(tags.last.end), ' Do you agree',
          reason: 'one space after the tag, then the next sentence: $out');
    });

    test('the tag is the doubled form the model needs', () {
      // One tag is silent or read aloud; two is the only form that performs.
      // This is the measured behaviour of the model, not a preference.
      const text = 'That joke was really funny.';
      final out = injectReplyTags(text,
          random: Random(7), chance: 1.0, repeatChance: 0.0);
      final tags = RegExp(r'<(breath|laugh|cough)>').allMatches(out).toList();
      expect(tags, hasLength(2));
      expect(tags[0].group(0), tags[1].group(0),
          reason: 'the model performs a tag only when it is doubled, and only '
              'the same tag twice');
      expect(out, 'That joke was really funny. <${tags[0].group(1)!}> '
          '<${tags[1].group(1)!}>');
    });

    test('the original text is not mutated', () {
      const text = 'One. Two. Three.';
      final before = text;
      injectReplyTags(text,
          random: Random(3), chance: 1.0, repeatChance: 1.0);
      expect(text, before);
    });

    test('multiple sentences can each get a tag', () {
      const text = 'First one. Second one. Third one. Fourth one.';
      final out = injectReplyTags(text,
          random: Random(5), chance: 1.0, repeatChance: 1.0);
      expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
          countTag(out, '<cough>'), 8,
          reason: 'four sentences, one doubled tag each');
      // Every tag must sit at a sentence end, so each "One." still reads as a
      // sentence and the inserted text never lands mid-word.
      expect(out, contains('First one. <'));
      expect(out, contains('Second one. <'));
      expect(out, contains('Third one. <'));
      expect(out, contains('Fourth one. <'));
    });

    test('only the working tags are ever used', () {
      const text = 'A. B. C. D. E. F. G. H.';
      for (var seed = 0; seed < 200; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 1.0);
        // The dead tags must never appear, whatever the roll does.
        for (final dead in ['sigh', 'groan', 'sad', 'sneeze', 'throatclear',
          'yawn', 'surprise']) {
          expect(out, isNot(contains('<$dead>')), reason: 'seed $seed');
        }
        for (final t in RegExp(r'<([a-z]+)>').allMatches(out)) {
          expect(kWorkingTags, contains('<${t.group(1)}>'));
        }
      }
    });

    test('text is returned untouched when there is nothing to say', () {
      expect(injectReplyTags('', random: Random(1)), '');
      expect(injectReplyTags('   ', random: Random(1)), '   ');
    });
  });

  group('injectReplyTags — chances', () {
    test('chance 0 never adds a tag', () {
      const text = 'One. Two. Three. Four. Five.';
      for (var seed = 0; seed < 100; seed++) {
        final out = injectReplyTags(text, random: Random(seed), chance: 0);
        expect(out, text, reason: 'seed $seed');
      }
    });

    test('chance 1 always adds a tag to the first sentence', () {
      const text = 'One.';
      for (var seed = 0; seed < 100; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 0.0);
        expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
            countTag(out, '<cough>'), 2,
            reason: 'seed $seed');
      }
    });

    test('the first tag is more likely than each later one', () {
      // The user asked for a 50% first tag and 25% per additional tag. Over
      // many seeds the first sentence must be tagged markedly more often than
      // the last. This is a statistical check, so it uses a wide margin and a
      // fixed seed to stay deterministic.
      const text = 'One. Two. Three. Four. Five.';
      final firstTagged = _timesTagged(text, 0, 2000, chance: 0.5,
          repeatChance: 0.25);
      final lastTagged = _timesTagged(text, 4, 2000, chance: 0.5,
          repeatChance: 0.25);
      expect(firstTagged, greaterThan(lastTagged * 3),
          reason: 'first=$firstTagged last=$lastTagged of 2000');
    });

    test('the observed rate is near the configured chance', () {
      // A sanity check on the actual numbers, with a generous band. If the
      // wiring is right, 0.5 lands close to 50%.
      const text = 'One.';
      final hits = _timesTagged(text, 0, 4000, chance: 0.5, repeatChance: 0.0);
      expect(hits / 4000, closeTo(0.5, 0.05));
    });

    test('lowering the chance lowers the rate, monotonically', () {
      // The knob the user wants for dialling tags down. It has to actually work
      // in both directions, not just reach zero.
      const text = 'One. Two. Three.';
      final high = _timesTagged(text, 0, 2000, chance: 0.9, repeatChance: 0.5);
      final mid = _timesTagged(text, 0, 2000, chance: 0.5, repeatChance: 0.25);
      final low = _timesTagged(text, 0, 2000, chance: 0.15, repeatChance: 0.05);
      expect(high, greaterThan(mid));
      expect(mid, greaterThan(low));
    });

    test('repeatChance 0 caps a long reply at one tag', () {
      const text = 'One. Two. Three. Four. Five. Six.';
      for (var seed = 0; seed < 50; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 0.0);
        expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
            countTag(out, '<cough>'), 2,
            reason: 'seed $seed');
      }
    });

    test('repeatChance 1 tags every sentence, and no more', () {
      const text = 'One. Two. Three.';
      final out = injectReplyTags(text,
          random: Random(11), chance: 1.0, repeatChance: 1.0);
      expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
          countTag(out, '<cough>'), 6);
    });

    test('a longer reply can carry more tags than a short one', () {
      const short = 'Just this.';
      const long = 'First thing. Second thing. Third thing. Fourth thing.';
      int tagsIn(String t) {
        final out = injectReplyTags(t,
            random: Random(99), chance: 1.0, repeatChance: 1.0);
        return countTag(out, '<breath>') + countTag(out, '<laugh>') +
            countTag(out, '<cough>');
      }

      expect(tagsIn(long), greaterThan(tagsIn(short)));
    });

    test('the tag pool can be narrowed without touching the code', () {
      const text = 'One. Two. Three. Four.';
      for (var seed = 0; seed < 100; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed),
            chance: 1.0,
            repeatChance: 1.0,
            tags: ['<cough>']);
        expect(out, isNot(contains('<breath>')));
        expect(out, isNot(contains('<laugh>')));
      }
    });

    test('an empty tag pool is a no-op rather than a crash', () {
      const text = 'One. Two.';
      expect(injectReplyTags(text, random: Random(1), tags: const []), text);
    });
  });

  group('injectReplyTags — the real reply shapes this app produces', () {
    test('a single short sentence, no punctuation', () {
      const text = 'Yeah, that sounds good to me';
      final out = injectReplyTags(text,
          random: Random(2), chance: 1.0, repeatChance: 0.0);
      expect(out, startsWith(text));
      // The original words are untouched, then a space and the doubled tag.
      final tail = out.substring(text.length);
      expect(tail, matches(r'^ <(breath|laugh|cough)> <(breath|laugh|cough)>$'),
          reason: 'got: ${jsonish(out)}');
      final m = RegExp(r'^ <(\w+)> <(\w+)>$').firstMatch(tail)!;
      expect(m.group(1), m.group(2));
    });

    test('a Japanese reply gets its tag after 。', () {
      const text = 'oudside いいえ。ほんとうに？';
      final out = injectReplyTags(text,
          random: Random(4), chance: 1.0, repeatChance: 1.0);
      expect(RegExp('。 <(breath|laugh|cough)>').hasMatch(out),
          isTrue,
          reason: 'a tag after 。 and before the space that follows it, or '
              'before the next sentence. Got: $out');
    });

    test('a reply containing a code snippet is not mangled', () {
      const text = 'Use 3.5 for the value. Then call it a day';
      final out = injectReplyTags(text,
          random: Random(6), chance: 1.0, repeatChance: 1.0);
      expect(out, contains('Use 3.5 for the value.'));
    });

    test('a reply with a newline splits and tags both halves', () {
      const text = 'first part\nsecond part';
      final out = injectReplyTags(text,
          random: Random(8), chance: 1.0, repeatChance: 1.0);
      expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
          countTag(out, '<cough>'), 4);
      // The tag belongs to the END of the first sentence, which is just before
      // the newline — not after it.
      expect(out, contains('first part <'));
      expect(out, contains('\nsecond part'));
    });
  });
}

/// How many of [n] seeds put a tag at the end of sentence [index] of [text].
///
/// Works from the ORIGINAL sentence offsets: injecting a tag shifts everything
/// after it, so a later sentence's offset in the output no longer matches the
/// offset in the input. The prefix `out[0:needle]` is therefore compared against
/// the input prefix to confirm the insertion we are looking at really is at
/// that position and not one that was pushed along by an earlier tag.
int _timesTagged(String text, int index, int n,
    {required double chance, required double repeatChance}) {
  final original = splitSentences(text);
  if (index >= original.length) {
    fail('sentence $index does not exist in ${jsonish(text)}');
  }
  final needle = original[index].end;
  var hits = 0;
  for (var seed = 0; seed < n; seed++) {
    final out = injectReplyTags(text,
        random: Random(seed), chance: chance, repeatChance: repeatChance);
    if (out.length < needle) continue;
    // An earlier tag may have shifted this offset; in that case this sentence's
    // tag is not at `needle` and does not count.
    if (out.substring(0, needle) != text.substring(0, needle)) continue;
    if (RegExp(r'^ <(breath|laugh|cough)>').hasMatch(out.substring(needle))) {
      hits++;
    }
  }
  return hits;
}

/// A short readable form of a string for failure messages.
String jsonish(Object? v) => '"${v.toString().replaceAll('\n', r'\n')}"';
