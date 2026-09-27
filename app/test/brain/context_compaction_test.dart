// Context compaction (Phase 14) — tested against a TINY synthetic window
// (a few hundred tokens) instead of a real 8k server, so the trigger, the
// "keep the latest half" rule and the safety fallbacks are all provable without
// booting a model.
//
// The contract under test:
//   * no LLM, no summarisation — pure truncation
//   * crossing the threshold keeps the LATEST HALF, drops the older half
//   * a history that already fits is never touched
//   * the newest message is never dropped, even if it alone overflows
//   * the system prompt is never part of what gets cut
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/chat_session.dart';
import 'package:kotoba/src/core/brain/context_budget.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/token_estimate.dart';

/// One "message" is just a token count in the pure tests, so the numbers are
/// exact rather than estimated.
int _fixed(String s) => estimateTokens(s);

void main() {
  group('constants', () {
    test('local window is hard-coded at 8k, threshold 0.8', () {
      expect(kLocalContextTokens, 8192);
      expect(kCompactionThreshold, 0.8);
      // The removed slider's range must not linger anywhere.
      expect(kOnlineContextTokens, greaterThan(kLocalContextTokens));
    });
  });

  group('keepCountAfterFirstCut', () {
    test('keeps exactly the latest half, rounded up', () {
      expect(keepCountAfterFirstCut(8), 4);
      expect(keepCountAfterFirstCut(9), 5); // ceil(9/2)
      expect(keepCountAfterFirstCut(10), 5);
      expect(keepCountAfterFirstCut(1), 1);
      expect(keepCountAfterFirstCut(0), 0);
    });
  });

  group('compactHistory (pure)', () {
    test('a history that fits is returned untouched', () {
      final h = [10, 10, 10];
      final out = compactHistory(
        history: h,
        limit: 1000,
        fixedTokens: 100,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out, equals(h));
    });

    test('over the threshold → keeps the latest half and drops the rest', () {
      // Budget = 100 × 0.8 = 80. Total = 20 × 5 = 100 (over), and the latest
      // half = 10 × 5 = 50 (fits) — so the first cut stands and the result is
      // EXACTLY the newest half.
      final h = List<int>.filled(20, 5);
      final out = compactHistory(
        history: h,
        limit: 100,
        fixedTokens: 0,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out.length, 10, reason: 'exactly the latest half');
      expect(out, equals(h.sublist(10)), reason: 'the NEWEST half');
    });

    test('the half is trimmed further ONLY when it alone does not fit', () {
      // Same total, but each message is fat: total = 200 (over) and the latest
      // half = 100 (still over the 80 budget), so the safety loop drops older
      // messages until it fits. Same rule, one extra stage.
      final out = compactHistory(
        history: List<int>.filled(20, 10),
        limit: 100,
        fixedTokens: 0,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out.length, 8, reason: '100 halved-and-further-trimmed to 80');
      expect(out, equals(List<int>.filled(8, 10)), reason: 'still the newest');
    });

    test('odd count → ceil(n/2) newest kept', () {
      final h = List<int>.filled(9, 10);
      final out = compactHistory(
        history: h,
        limit: 100,
        fixedTokens: 0,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out.length, 5);
      expect(out, equals(h.sublist(4)));
    });

    test('result is always a suffix of the input (newest kept)', () {
      final h = [1, 2, 3, 4, 5, 6, 7, 8];
      final out = compactHistory(
        history: h,
        limit: 30,
        fixedTokens: 0,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(h.sublist(h.length - out.length), equals(out));
    });

    test('fixed overhead counts toward the budget', () {
      // 10 × 10 = 100 tokens of history but only 20 of budget left after the
      // fixed cost, so it must compact.
      final out = compactHistory(
        history: List<int>.filled(10, 10),
        limit: 100,
        fixedTokens: 80,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out.length, lessThan(10));
    });

    test('an oversized NEWEST message is still kept (never empty)', () {
      // The last message alone exceeds the whole budget. Dropping it would
      // discard the turn the user just sent, which is worse than one long
      // request — so exactly one message survives.
      final out = compactHistory(
        history: [5, 5, 500],
        limit: 50,
        fixedTokens: 0,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out, equals([500]));
    });

    test('safety loop trims below half when the half alone cannot fit', () {
      // 8 × 20 = 160, budget 80: the latest half (4 × 20 = 80) fits exactly,
      // but make each message fat enough that half is still too much.
      final out = compactHistory(
        history: List<int>.filled(8, 30),
        limit: 100,
        fixedTokens: 0,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out.length, lessThan(4));
      expect(out, equals(List<int>.filled(out.length, 30)));
    });

    test('empty history is a no-op', () {
      final out = compactHistory(
        history: <int>[],
        limit: 10,
        fixedTokens: 0,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(out, isEmpty);
    });
  });

  group('ChatSession.compactIfNeeded', () {
    /// A session whose messages are `n` copies of [body] characters, so the
    /// estimate is predictable: CJK counts as ~1 token per char.
    ChatSession sessionWith(int n, {String body = 'あ'}) {
      final s = ChatSession(
        client: LlmClient(streaming: false),
        systemPrompt: 'SYS',
      );
      for (var i = 0; i < n; i++) {
        s.addUserMessage('$body$i');
        s.recordReply('$body-reply-$i');
      }
      return s;
    }

    test('compacts and keeps the NEWEST half of the exchange', () {
      final s = sessionWith(20); // 40 messages
      final before = s.messageCount;
      expect(before, 40);

      final report = s.compactIfNeeded(
        limit: 60, // tiny window
        fixedTokens: 10,
        threshold: 0.8,
      );
      expect(report, isNotNull);
      expect(report!.compacted, isTrue);
      expect(report.messagesBefore, 40);
      // 40 messages → 20 kept, then any leading assistant turn trimmed.
      expect(s.messageCount, lessThanOrEqualTo(20));
      expect(s.messageCount, greaterThan(0));
      expect(report.tokensAfter, lessThan(report.tokensBefore));
    });

    test('the newest message always survives compaction', () {
      final s = sessionWith(20);
      final newest = s.messages.last['content'];
      s.compactIfNeeded(limit: 60, fixedTokens: 10, threshold: 0.8);
      expect(s.messages.last['content'], newest);
    });

    test('the KEPT messages are the latest ones (suffix preserved)', () {
      final s = sessionWith(20);
      final original = s.messages.map((m) => '${m['role']}:${m['content']}').toList();
      s.compactIfNeeded(limit: 60, fixedTokens: 10, threshold: 0.8);
      final after = s.messages.map((m) => '${m['role']}:${m['content']}').toList();
      expect(after, equals(original.sublist(original.length - after.length)));
    });

    test('history that fits is not touched', () {
      final s = sessionWith(2); // 4 short messages
      final before = s.messages.map((m) => '${m['role']}:${m['content']}').toList();
      final report = s.compactIfNeeded(
        limit: 100000,
        fixedTokens: 10,
        threshold: 0.8,
      );
      expect(report, isNull);
      expect(s.messages.map((m) => '${m['role']}:${m['content']}').toList(),
          equals(before));
    });

    test('roles still alternate and the history opens with a user turn',
        () {
      final s = sessionWith(20);
      s.compactIfNeeded(limit: 60, fixedTokens: 10, threshold: 0.8);
      // Never hand a chat template an orphan assistant reply.
      expect(s.messages.first['role'], 'user');
      for (var i = 1; i < s.messages.length; i++) {
        expect(s.messages[i]['role'], isNot(s.messages[i - 1]['role']),
            reason: 'two identical role turns in a row at index $i');
      }
    });

    test('compaction is idempotent: a second pass changes nothing', () {
      final s = sessionWith(20);
      s.compactIfNeeded(limit: 60, fixedTokens: 10, threshold: 0.8);
      final afterFirst = s.messages.map((m) => '${m['role']}:${m['content']}').toList();
      final second = s.compactIfNeeded(
        limit: 60,
        fixedTokens: 10,
        threshold: 0.8,
      );
      expect(second, isNull);
      expect(s.messages.map((m) => '${m['role']}:${m['content']}').toList(),
          equals(afterFirst));
    });

    test('a single huge message is kept rather than dropped', () {
      final s = ChatSession(
        client: LlmClient(streaming: false),
        systemPrompt: 'SYS',
      );
      s.addUserMessage('あ' * 5000); // far past any small limit
      final report = s.compactIfNeeded(
        limit: 100,
        fixedTokens: 10,
        threshold: 0.8,
      );
      expect(s.messageCount, 1);
      expect(s.messages.first['content'], 'あ' * 5000);
      // Nothing was dropped, so there is no compaction to report.
      expect(report, isNull);
    });

    test('the system prompt is never part of the cut', () {
      // `systemPrompt` is a separate field, never in `messages`, so compaction
      // cannot reach it. Assert the invariant that makes that true.
      final s = sessionWith(20);
      s.compactIfNeeded(limit: 60, fixedTokens: 10, threshold: 0.8);
      expect(s.systemPrompt, 'SYS');
      expect(s.messages.every((m) => m['role'] != 'system'), isTrue);
    });

    test('empty session is a no-op', () {
      final s = ChatSession(
        client: LlmClient(streaming: false),
        systemPrompt: 'SYS',
      );
      expect(s.compactIfNeeded(limit: 10, fixedTokens: 5), isNull);
      expect(s.messageCount, 0);
    });
  });
}
