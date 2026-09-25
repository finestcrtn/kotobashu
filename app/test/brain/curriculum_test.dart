import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/prompts/curriculum.dart';

void main() {
  group('curriculum seeds', () {
    for (var level = 0; level <= 3; level++) {
      test('level $level has sane, specific triggers (no single characters)',
          () {
        final seed = curriculumSeed(level);
        final m = RegExp(r'triggers:\s*\[([^\]]*)\]').firstMatch(seed);
        expect(m, isNotNull, reason: 'level $level must have front-matter');
        final raw = m!.group(1)!;
        final triggers = RegExp(r'"([^"]+)"')
            .allMatches(raw)
            .map((e) => e.group(1)!)
            .toList();
        expect(triggers, isNotEmpty);
        for (final t in triggers) {
          // A 1-char trigger like "は"/"を" matches half of Japanese text and
          // hijacks roleplay/other turns (the scene-flip bug). Specific only.
          expect(t.trim().length, greaterThan(1),
              reason: 'level $level trigger «$t» is too broad');
        }
      });
    }

    test('level 0 no longer triggers on bare particles', () {
      final seed = curriculumSeed(0);
      expect(seed, isNot(contains('"は"')));
      expect(seed, isNot(contains('"を"')));
    });
  });
}