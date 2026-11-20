import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/context_budget.dart';
import 'package:kotoba/src/core/brain/token_estimate.dart';

void main() {
  group('estimateTokens', () {
    test('counts CJK nearly one-to-one and ASCII ~4 chars per token', () {
      // 240 Japanese chars ≈ 240 tokens.
      final ja = 'あ' * 240;
      expect(estimateTokens(ja), inInclusiveRange(230, 250));

      // 400 ASCII chars ≈ 100 tokens.
      final en = 'a' * 400;
      expect(estimateTokens(en), inInclusiveRange(90, 130));
    });

    test('encodes maps via JSON and still estimates', () {
      final tokens = estimateTokens({'a': 'カフェに行きたい'});
      expect(tokens, greaterThan(0));
    });
  });

  group('capByTokens', () {
    test('keeps estimated tokens under the cap', () {
      final long = 'こんにちは '.padRight(4000, 'あ');
      final capped = capByTokens(long, 500);
      expect(estimateTokens(capped), lessThanOrEqualTo(500 + 5));
      expect(long.length, greaterThan(capped.length));
    });
  });

  group('context budget', () {
    // CompactionLimits and estimateServedTokens were part of the retired LLM
    // summarisation feature. The live budget is these three constants, used by
    // context_budget.dart and ChatSession.compactIfNeeded.
    test('local and online windows keep their documented sizes', () {
      expect(kLocalContextTokens, 8192);
      expect(kOnlineContextTokens, greaterThan(kLocalContextTokens));
      expect(kCompactionThreshold, inInclusiveRange(0.5, 0.9));
    });

    test('token estimates grow with the text they measure', () {
      expect(
        estimateTokens('a short line ' * 20),
        lessThan(estimateTokens('a short line ' * 200)),
      );
    });
  });
}
