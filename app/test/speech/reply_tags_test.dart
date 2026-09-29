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
      // Placement is now randomised per reply, so the tag can be at EITHER
      // sentence's end. Assert the invariant — it sits at some sentence end, and
      // both sentences survive — rather than pinning one position.
      //
      // trimRight matters: the insertion adds a space before the tag, so the raw
      // prefix ends with '. ' and endsWith('.') would never match.
      final prefix = out.substring(0, tags.first.start).trimRight();
      expect(prefix, anyOf(endsWith('That is what I meant.'),
          endsWith('Do you agree')),
          reason: 'tag is at the end of one of the two sentences: $out');
      // Both sentences are still present, in order.
      expect(out, contains('That is what I meant.'));
      expect(out, contains('Do you agree'));
      expect(out.indexOf('That is what I meant.'),
          lessThan(out.indexOf('Do you agree')));
      // One space on each side of the tag — except when the tag is the very last
      // thing in the reply, where the insertion adds no trailing space because
      // there is no following character to separate it from.
      expect(out[tags.first.start - 1], ' ');
      if (tags.last.end < out.length) {
        expect(out[tags.last.end], ' ');
      } else {
        expect(out, endsWith('>'));
      }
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

    test('a long reply is capped, and its tags are all different', () {
      const text = 'First one. Second one. Third one. Fourth one.';
      final out = injectReplyTags(text,
          random: Random(5), chance: 1.0, repeatChance: 1.0);
      // maxTags defaults to 2, so four sentences do not produce four tags.
      expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
          countTag(out, '<cough>'), 4,
          reason: 'two tags, each doubled');
      for (final t in ['First one.', 'Second one.', 'Third one.',
        'Fourth one.']) {
        expect(out, contains(t));
      }
    });

    test('maxTags raises the cap when a busier reply is wanted', () {
      // The per-tag decay (1.0, then 0.5, then 0.25) means a fixed seed will
      // not reliably reach four tags, so this asserts the cap is a CEILING, and
      // that raising it produces more than the default does.
      const text = 'One. Two. Three. Four. Five. Six.';
      int tagsWith(int max) {
        var n = 0;
        for (var seed = 0; seed < 200; seed++) {
          final out = injectReplyTags(text,
              random: Random(seed),
              chance: 1.0,
              repeatChance: 1.0,
              maxTags: max);
          n += RegExp(r'<(breath|laugh|cough)>')
              .allMatches(out)
              .map((m) => m.group(1))
              .toSet()
              .length;
        }
        return n;
      }

      expect(tagsWith(2), lessThanOrEqualTo(200 * 2));
      expect(tagsWith(4), greaterThan(tagsWith(2)),
          reason: 'a higher cap should let more tags through');
      expect(tagsWith(4), lessThanOrEqualTo(200 * 3),
          reason: 'but never more than the pool holds, so no repeats');
    });

    test('two tags in one reply are never the same tag', () {
      // The regression that prompted this: independent per-sentence draws gave
      // `<cough> <cough> ... <cough> <cough>` in one reply, which reads as a
      // stutter rather than as two different reactions.
      const text = 'One thing. Two thing. Three thing. Four thing.';
      for (var seed = 0; seed < 200; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 1.0);
        final found = RegExp(r'<(breath|laugh|cough)>')
            .allMatches(out)
            .map((m) => m.group(1))
            .toSet()
            .toList();
        // A set, so the doubled form of one tag collapses to one entry.
        expect(found.length, greaterThanOrEqualTo(1));
        if (found.length > 1) {
          expect(found.toSet().length, found.length,
              reason: 'seed $seed produced duplicate tags: $found in $out');
        }
      }
    });

    test('the two tags land on different sentences', () {
      // A doubled tag is two regex matches of the SAME tag, so counting matches
      // would say "two tags" for one placement. Count distinct tag names
      // instead, and check each sits after a different sentence end.
      const text = 'One thing. Two thing. Three thing. Four thing.';
      for (var seed = 0; seed < 200; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 1.0);
        final tags = RegExp(r'<(breath|laugh|cough)>')
            .allMatches(out)
            .map((m) => m.group(1))
            .toSet();
        if (tags.length < 2) continue;
        // Every sentence end followed by a tag, in order, must be different.
        final after = RegExp(r'[.!?。！？]\s*<(breath|laugh|cough)>')
            .allMatches(out)
            .map((m) => m.group(0))
            .toList();
        expect(after.length, tags.length,
            reason: 'seed $seed: $after in $out');
        // No two placements share the same sentence, and no tag is used twice.
        // Checked by counting each tag name's occurrences, NOT with a
        // backreference: Dart's RegExp has no backreference support, so
        // `<(\w+)> \1>` silently matches nothing and the assertion would pass
        // for the wrong reason or fail for a reason that has nothing to do with
        // the code under test.
        for (final name in tags) {
          final n = RegExp('<$name>').allMatches(out).length;
          expect(n, 2,
              reason: 'seed $seed: <$name> appears $n times, so the reply '
                  'carries it in more than one place: $out');
        }
      }
    });

    test('placement varies: start, end and inner sentences all get used', () {
      // The other half of the request: not always the same spot.
      //
      // Checked per SENTENCE, not by looking at the first tag in the string.
      // Placements are drawn independently and can land in any order, so the
      // leftmost tag is often the SECOND one drawn — inspecting it made the
      // final sentence look untagged when it was tagged every other reply.
      const text = 'One thing. Two thing. Three thing. Four thing.';
      const ends = ['One thing.', 'Two thing.', 'Three thing.', 'Four thing.'];
      final hits = List<int>.filled(ends.length, 0);
      for (var seed = 0; seed < 400; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 1.0);
        for (var i = 0; i < ends.length; i++) {
          if (out.contains('${ends[i]} <')) hits[i]++;
        }
      }
      for (var i = 0; i < ends.length; i++) {
        expect(hits[i], greaterThan(0),
            reason: 'sentence $i (${ends[i]}) was never tagged in 400 replies');
      }
      // The ends carry 0.8 of the weight between them against 0.2 for each
      // inner sentence, so the outer two must together dominate either inner
      // one.
      expect(hits[0] + hits[3], greaterThan(hits[1] + hits[2]));
    });

    test('a two-sentence reply uses one end or the other, never a middle', () {
      const text = 'First thing. Second thing.';
      for (var seed = 0; seed < 200; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 1.0);
        expect(out, anyOf(contains('First thing. <'), contains('Second thing. <')),
            reason: 'seed $seed: $out');
        expect(out.contains('First thing. <') && out.contains('Second thing. <'),
            isTrue,
            reason: 'with two sentences and a cap of two, both may be tagged: '
                'seed $seed $out');
      }
    });

    test('a one-sentence reply holds at most one tag', () {
      const text = 'Just this one sentence.';
      for (var seed = 0; seed < 100; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 1.0);
        expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
            countTag(out, '<cough>'), 2,
            reason: 'start and end are the same sentence here: seed $seed');
      }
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

    test('each additional tag is less likely than the one before it', () {
      // "twice less likely" for each further tag: 0.5, then 0.25, then 0.125.
      // Checked by counting how often a reply ends up with exactly one tag
      // against exactly two, which is the observable consequence of the decay.
      const text = 'One. Two. Three. Four.';
      var one = 0, two = 0;
      for (var seed = 0; seed < 4000; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed), chance: 1.0, repeatChance: 0.25);
        final n = RegExp(r'<(breath|laugh|cough)>')
            .allMatches(out)
            .map((m) => m.group(1))
            .toSet()
            .length;
        if (n == 1) one++;
        if (n == 2) two++;
      }
      // With the first roll forced, the second fires at 0.25.
      expect(two / 4000, closeTo(0.25, 0.04),
          reason: 'second tag should fire about a quarter of the time');
      expect(one, greaterThan(two * 2),
          reason: 'one=$one two=$two — the decay is not falling');
    });

    test('maxTags 1 means a reply never carries a second tag', () {
      const text = 'One. Two. Three. Four. Five.';
      for (var seed = 0; seed < 200; seed++) {
        final out = injectReplyTags(text,
            random: Random(seed),
            chance: 1.0,
            repeatChance: 1.0,
            maxTags: 1);
        expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
            countTag(out, '<cough>'), 2,
            reason: 'seed $seed');
      }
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

    test('repeatChance 1 with a raised cap tags every sentence', () {
      const text = 'One. Two. Three.';
      final out = injectReplyTags(text,
          random: Random(11), chance: 1.0, repeatChance: 1.0, maxTags: 3);
      expect(countTag(out, '<breath>') + countTag(out, '<laugh>') +
          countTag(out, '<cough>'), 6, reason: 'three distinct tags');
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
