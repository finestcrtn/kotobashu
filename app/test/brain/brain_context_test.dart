// BrainContext assembles the system prompt the model actually sees. The old
// env/user-info/reference/persistent/mode/cefr injection was retired; what
// remains is the level placeholder and the personality text. These tests pin
// the live contract so an edit to either injection cannot silently disappear.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/prompts/level_prompt.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';

const levels = [
  LevelInfo(1, 'Beginner', 'LEVEL ONE RULES'),
  LevelInfo(2, 'Elementary', 'LEVEL TWO RULES'),
  LevelInfo(5, 'Advanced', 'LEVEL FIVE RULES'),
];

void main() {
  group('BrainContext.build', () {
    test('injects the chosen level into the master prompt', () {
      final p = BrainContext.build(
        levels: levels,
        level: 2,
        masterPromptOverride: 'HEAD\n{level}\nTAIL',
      );
      expect(p, 'HEAD\nLEVEL TWO RULES\nTAIL');
    });

    test('clamps an out-of-range level instead of leaving a blank slot', () {
      final p = BrainContext.build(
        levels: levels,
        level: 99,
        masterPromptOverride: 'A {level} B',
      );
      expect(p, contains('LEVEL FIVE RULES'));
      expect(p, isNot(contains('{level}')));
    });

    test('an empty override falls back to the shipped master prompt', () {
      final p = BrainContext.build(levels: levels, masterPromptOverride: '  ');
      expect(p, contains('You are Kotobashu'));
      expect(identical(p, masterPrompt), isFalse);
    });

    test('personality text is injected alongside the level', () {
      final p = BrainContext.build(
        levels: levels,
        level: 1,
        masterPromptOverride: 'M {personality} {level}',
        personalityText: 'CALM PERSONALITY',
      );
      expect(p, contains('CALM PERSONALITY'));
      expect(p, contains('LEVEL ONE RULES'));
    });
  });

  group('BrainContext.levelInjection', () {
    test('reports how many placeholders were replaced', () {
      final r = BrainContext.levelInjection(
        levels: levels,
        level: 1,
        masterPromptOverride: '{level} and {level}',
      );
      expect(r.replaced, 2);
      expect(r.applied, isTrue);
      expect(r.level, 1);
      expect(r.prompt, 'LEVEL ONE RULES and LEVEL ONE RULES');
    });

    test('reports a missing placeholder rather than throwing', () {
      final r = BrainContext.levelInjection(
        levels: levels,
        level: 1,
        masterPromptOverride: 'no slot here',
      );
      expect(r.replaced, 0);
      expect(r.applied, isFalse);
      expect(r.prompt, 'no slot here');
    });
  });
}
