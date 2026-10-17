import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/compaction/compactor.dart';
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

  group('CompactionLimits', () {
    test('usable window keeps headroom for the local model (16k - buffer)', () {
      expect(
        CompactionLimits.usableTokens(
          contextTokens: CompactionLimits.localContextTokens,
        ),
        CompactionLimits.localContextTokens - CompactionLimits.sessionBufferTokens,
      );
    });

    test('usable window for the big online model is large', () {
      final usable = CompactionLimits.usableTokens(
        contextTokens: CompactionLimits.onlineContextTokens,
      );
      expect(usable, greaterThan(100000));
    });

    test('estimateServedTokens measures system + messages + pending user', () {
      final tokens = estimateServedTokens(
        systemPrompt: 'You are Kotobashu' * 100,
        messages: [
          {'role': 'user', 'content': 'おはよう'},
          {'role': 'assistant', 'content': 'こんにちは！' * 40},
        ],
        pendingText: '何をしているの？',
      );
      final noPending = estimateServedTokens(
        systemPrompt: 'You are Kotobashu' * 100,
        messages: [
          {'role': 'user', 'content': 'おはよう'},
          {'role': 'assistant', 'content': 'こんにちは！' * 40},
        ],
      );
      expect(tokens, greaterThan(noPending));
      expect(noPending, greaterThan(0));
    });
  });
}