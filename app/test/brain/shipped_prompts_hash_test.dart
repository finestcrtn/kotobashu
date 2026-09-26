import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';

void main() {
  group('shippedPromptsHash', () {
    test('stable across calls (safe to persist in config.json)', () {
      expect(shippedPromptsHash(), shippedPromptsHash());
    });

    test('16 lowercase hex chars', () {
      expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(shippedPromptsHash()), isTrue);
    });

    test('editing ANY one prompt changes the revision', () {
      final base = shippedPromptsHash();
      expect(hashPrompts('$masterPrompt\n', suggestPrompt, translatePrompt,
          correctPrompt), isNot(base));
      expect(hashPrompts(masterPrompt, '$suggestPrompt\n', translatePrompt,
          correctPrompt), isNot(base));
      expect(hashPrompts(masterPrompt, suggestPrompt, '$translatePrompt\n',
          correctPrompt), isNot(base));
      expect(hashPrompts(masterPrompt, suggestPrompt, translatePrompt,
          '$correctPrompt\n'), isNot(base));
    });

    test('prompt order matters (no silent swaps)', () {
      expect(
        hashPrompts(suggestPrompt, masterPrompt, translatePrompt,
            correctPrompt),
        isNot(shippedPromptsHash()),
      );
    });
  });
}
