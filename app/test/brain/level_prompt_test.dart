import 'dart:io';

// Gates for the {level} injection.
//
// The failure this guards is invisible from the outside: if the placeholder is
// missing from the master prompt, or the asset fails to load, the app boots
// happily and the model simply behaves with no level information. Nothing throws
// and nothing looks broken, so every one of these asserts on the exact text that
// would be sent.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/prompts/level_prompt.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';

const _levels = [
  LevelInfo(1, 'Total beginner', 'LEVEL ONE TEXT. no Japanese at all.'),
  LevelInfo(2, 'Just started', 'LEVEL TWO TEXT. a few greetings.'),
  LevelInfo(3, 'Getting by', 'LEVEL THREE TEXT. simple sentences.'),
  LevelInfo(4, 'Comfortable', 'LEVEL FOUR TEXT. everyday conversation.'),
  LevelInfo(5, 'Fluent', 'LEVEL FIVE TEXT. real complicated things.'),
];

void main() {
  group('the shipped master prompt carries the placeholder', () {
    test('exactly one {level} token, on its own line', () {
      // A test on the const, not on the runtime file, so the placeholder cannot
      // go missing in a prompt edit without a failure here.
      final hits = RegExp(RegExp.escape(kLevelPlaceholder))
          .allMatches(masterPrompt)
          .length;
      expect(hits, 1, reason: 'master prompt has $hits occurrences');
    });

    test('it sits on the line right after the "NOT an AI" sentence', () {
      final lines = masterPrompt.split('\n');
      final idx = lines.indexWhere((l) => l.contains(kLevelPlaceholder));
      expect(idx, greaterThan(0));
      expect(lines[idx - 1], contains('You are NOT an AI, NOT an assistant.'),
          reason: 'line ${idx - 1} is «${lines[idx - 1]}»');
      expect(lines[idx].trim(), kLevelPlaceholder,
          reason: 'the placeholder must be alone on its line');
    });

    test('the hardcoded level sentence is gone', () {
      // Removed deliberately: with {level} in place, a fixed "Level is N4,
      // elementary to intermediate. Friend is not fluent." in the same prompt
      // would either contradict the setting or be ignored, and the model would
      // have to reconcile two statements about the same thing.
      expect(masterPrompt, isNot(contains('Level is N4')));
      expect(masterPrompt, isNot(contains('Friend is not fluent')));
    });

    test('the surrounding sentence it was embedded in is intact', () {
      // The removed text sat in the middle of a line, not on its own. Assert
      // both halves survived so a future edit cannot quietly take the goal
      // statement with it.
      expect(masterPrompt, startsWith('You are Kotobashu, a real bilingual person '
          'chatting with a friend who is learning Japanese.'));
      expect(masterPrompt, contains('Your goal is to make them fluent'));
    });
  });

  group('parseLevels', () {
    test('reads the five levels, sorted by number', () {
      final parsed = parseLevels('''
        {"levels": [
          {"level": 2, "name": "b", "text": "two"},
          {"level": 1, "name": "a", "text": "one"},
          {"level": 5, "name": "e", "text": "five"},
          {"level": 3, "name": "c", "text": "three"},
          {"level": 4, "name": "d", "text": "four"}
        ]}''');
      expect(parsed.map((l) => l.level), [1, 2, 3, 4, 5]);
      expect(parsed.first.text, 'one');
    });

    test('a level with no name gets a generated one', () {
      final parsed = parseLevels('{"levels": [{"level": 1, "text": "x"}]}');
      expect(parsed.single.name, 'Level 1');
    });

    test('the shipped asset parses and has exactly five levels', () {
      // Reading the real file from disk rather than an inline copy, so a typo in
      // assets/levels.json fails here instead of at boot.
      final raw = File('assets/levels.json').readAsStringSync();
      final parsed = parseLevels(raw);
      expect(parsed, hasLength(5));
      expect(parsed.map((l) => l.level), [1, 2, 3, 4, 5]);
      for (final l in parsed) {
        expect(l.text, isNotEmpty);
        expect(l.name, isNotEmpty);
        // One-liners, as asked: a level description that runs to a paragraph
        // would dominate the prompt and push the rules out of attention.
        expect(l.text.split('\n'), hasLength(1), reason: 'level ${l.level}');
      }
    });

    test('malformed input is rejected with a reason, not silently ignored', () {
      // An empty level list would leave {level} unfilled and look exactly like a
      // level that does not matter, so a broken asset must be loud.
      expect(() => parseLevels('not json'), throwsFormatException);
      expect(() => parseLevels('[]'), throwsFormatException);
      expect(() => parseLevels('{"levels": {}}'), throwsFormatException);
      expect(() => parseLevels('{"levels": []}'), throwsFormatException);
      expect(() => parseLevels('{"levels": [{"name":"x","text":"y"}]}'),
          throwsFormatException);
      expect(() => parseLevels('{"levels": [{"level":1}]}'),
          throwsFormatException);
      expect(
          () => parseLevels(
              '{"levels": [{"level":1,"text":"a"},{"level":1,"text":"b"}]}'),
          throwsFormatException);
    });

    test('the error says which level is at fault', () {
      try {
        parseLevels('{"levels": [{"level": 4, "text": ""}]}');
        fail('should have thrown');
      } on FormatException catch (e) {
        expect(e.message, contains('level 4'));
      }
    });
  });

  group('clampLevel', () {
    test('holds 1..5 and clamps either side', () {
      expect(clampLevel(0), 1);
      expect(clampLevel(-9), 1);
      expect(clampLevel(1), 1);
      expect(clampLevel(3), 3);
      expect(clampLevel(5), 5);
      expect(clampLevel(6), 5);
      expect(clampLevel(999), 5);
    });
  });

  group('the settings blurb is separate from the injected rules', () {
    test('summary is used when present', () {
      final parsed = parseLevels('{"levels": ['
          '{"level": 1, "name": "For starters", '
          '"summary": "Complete beginner.", "text": "LONG RULES HERE"}]}');
      expect(parsed.single.blurb, 'Complete beginner.');
      expect(parsed.single.text, 'LONG RULES HERE');
    });

    test('a file with no summary falls back to the text', () {
      // A levels.json written before the split must still work, and must not
      // silently render a blank subtitle.
      final parsed = parseLevels(
          '{"levels": [{"level": 1, "name": "n", "text": "only text"}]}');
      expect(parsed.single.summary, isEmpty);
      expect(parsed.single.blurb, 'only text');
    });

    test('the shipped file has a summary for every level, and it is short', () {
      final raw = File('assets/levels.json').readAsStringSync();
      for (final l in parseLevels(raw)) {
        expect(l.summary, isNotEmpty,
            reason: 'level ${l.level} has no settings blurb');
        // A blurb is read at a glance in a list. If it runs long the settings
        // page is a wall of text again, which is what this split exists to stop.
        expect(l.summary.length, lessThanOrEqualTo(70),
            reason: 'level ${l.level} blurb is too long: "${l.summary}"');
        expect(l.blurb, isNot(contains('MUST')),
            reason: 'a blurb is not a rule block: "${l.summary}"');
      }
    });
  });

  group('injected rules are written as imperatives', () {
    test('the SHIPPED injections use MUST / NEVER / ALWAYS', () {
      // Structural gate on the live asset, not on a draft, so the imperative
      // style cannot be lost in a later edit of the level wording. This is the
      // reason the injections are written as commands at all: a small model
      // follows a house style of imperatives, and the rest of the master prompt
      // is one long list of them.
      final raw = File('assets/levels.json').readAsStringSync();
      final parsed = parseLevels(raw);
      expect(parsed, hasLength(5));
      for (final l in parsed) {
        final t = l.text;
        expect(t, contains('MUST'), reason: 'level ${l.level} has no MUST');
        expect(t, contains('NEVER'), reason: 'level ${l.level} has no NEVER');
        expect(t, contains('ALWAYS'),
            reason: 'level ${l.level} has no ALWAYS');
        expect(t, contains('LEVEL ${l.level}'),
            reason: 'level ${l.level} never states which level it is');
      }
    });

    test('the ladder is ordered and the extremes hold their rules', () {
      final parsed = parseLevels(
          File('assets/levels.json').readAsStringSync());
      for (var i = 0; i < parsed.length; i++) {
        expect(parsed[i].level, i + 1);
      }
      // Level 5 must be the strictest about not simplifying or teaching.
      expect(parsed[4].text, contains('NEVER simplify'));
      expect(parsed[4].text, contains('NEVER teach'));
      // Level 1 must be the strictest about being simple. This is the removed
      // "NEVER use complicated intermediate Japanese vocabulary" rule, which is
      // a per-level fact now rather than a global one.
      expect(parsed[0].text, contains('NEVER use complicated vocabulary'));
    });
  });

  group('levelTextFor', () {
    test('returns the text for an exact level', () {
      expect(levelTextFor(_levels, 1), 'LEVEL ONE TEXT. no Japanese at all.');
      expect(levelTextFor(_levels, 5), 'LEVEL FIVE TEXT. real complicated things.');
    });

    test('returns null for a level the file does not have', () {
      // Null, not empty string, so the caller can tell a missing level from a
      // deliberately blank one.
      expect(levelTextFor(_levels, 9), isNull);
      expect(levelTextFor(const [], 1), isNull);
    });
  });

  group('injectLevel', () {
    test('replaces the placeholder with that level text', () {
      const master = 'intro\n{level}\nCRITICAL RULES:\n';
      final r = injectLevel(master, 'LEVEL THREE', level: 3);
      expect(r.applied, isTrue);
      expect(r.replaced, 1);
      expect(r.level, 3);
      expect(r.prompt, 'intro\nLEVEL THREE\nCRITICAL RULES:\n');
      expect(r.prompt, isNot(contains(kLevelPlaceholder)));
    });

    test('a different level gives different text', () {
      const master = 'intro\n{level}\nrules';
      for (var l = 1; l <= 5; l++) {
        final r = injectLevel(master, levelTextFor(_levels, l), level: l);
        expect(r.applied, isTrue, reason: 'level $l was not injected');
        expect(r.prompt, contains(levelTextFor(_levels, l)!),
            reason: 'level $l produced the wrong text');
      }
    });

    test('replaces EVERY occurrence, not just the first', () {
      // If the user duplicates the slot in their own edit, both spots should
      // describe the same level rather than one keeping a literal "{level}".
      const master = '{level}\nmiddle\n{level}';
      final r = injectLevel(master, 'X', level: 1);
      expect(r.replaced, 2);
      expect(r.prompt, 'X\nmiddle\nX');
    });

    test('reports NOT applied when the prompt has no placeholder', () {
      // The invisible failure. Must be reported rather than thrown, so a
      // hand-edited master.md degrades to "no level" instead of a boot crash.
      const master = 'no slot here at all';
      final r = injectLevel(master, 'LEVEL ONE', level: 1);
      expect(r.applied, isFalse);
      expect(r.replaced, 0);
      expect(r.prompt, master, reason: 'the prompt is returned untouched');
    });

    test('reports NOT applied when there is no text for the level', () {
      const master = 'a\n{level}\nb';
      final r = injectLevel(master, levelTextFor(_levels, 7), level: 7);
      expect(r.applied, isFalse);
      expect(r.prompt, contains(kLevelPlaceholder),
          reason: 'the slot stays literal rather than becoming an empty line');
    });

    test('reports NOT applied for blank text', () {
      const master = 'a\n{level}\nb';
      for (final blank in [null, '', '   ']) {
        final r = injectLevel(master, blank, level: 1);
        expect(r.applied, isFalse);
        expect(r.prompt, master);
      }
    });
  });

  group('BrainContext', () {
    test('builds from the override and injects the level', () {
      const master = 'HEAD\n{level}\nTAIL';
      final out = BrainContext.build(
        levels: _levels,
        level: 4,
        masterPromptOverride: master,
      );
      expect(out, 'HEAD\n${levelTextFor(_levels, 4)}\nTAIL');
    });

    test('falls back to the shipped const when the override is blank', () {
      // A wiped references directory must still produce a working prompt rather
      // than a stub.
      for (final blank in [null, '', '   ']) {
        final r = BrainContext.levelInjection(
          levels: _levels,
          level: 2,
          masterPromptOverride: blank,
        );
        expect(r.applied, isTrue,
            reason: 'the shipped const has the placeholder');
        expect(r.prompt, isNot(contains(kLevelPlaceholder)));
      }
    });

    test('clamps an out-of-range level rather than failing', () {
      const master = '{level}';
      expect(BrainContext.build(levels: _levels, level: 99,
              masterPromptOverride: master),
          contains(levelTextFor(_levels, 5)));
      expect(BrainContext.build(levels: _levels, level: -4,
              masterPromptOverride: master),
          contains(levelTextFor(_levels, 1)));
    });

    test('with no levels loaded the prompt is returned untouched', () {
      const master = 'HEAD\n{level}\nTAIL';
      final r = BrainContext.levelInjection(masterPromptOverride: master);
      expect(r.applied, isFalse);
      expect(r.prompt, master);
    });

    test('the shipped prompt injects for every level, and each differs', () {
      // The end-to-end check against the real const, not a fixture.
      final built = <int, String>{};
      for (var l = 1; l <= 5; l++) {
        final r = BrainContext.levelInjection(levels: _levels, level: l);
        expect(r.applied, isTrue, reason: 'level $l was not injected');
        built[l] = r.prompt;
        expect(r.prompt, contains(levelTextFor(_levels, l)!));
        // The rest of the prompt is untouched: nothing may be lost by injecting.
        expect(r.prompt, contains('CRITICAL RULES:'));
        expect(r.prompt, contains('You are NOT an AI, NOT an assistant.'));
      }
      // And the five prompts are genuinely five different prompts.
      expect(built.values.toSet(), hasLength(5));
    });
  });
}
