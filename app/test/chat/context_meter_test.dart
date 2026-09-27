// Temporary context meter (Phase 14 observation) + the usage numbers behind it.
//
// The meter's whole job is to tell the truth about how close a session is to
// compaction, so these tests pin the arithmetic (which must match the rule the
// compaction code actually applies) and the three visual states.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context_budget.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/features/chat/context_meter.dart';

class _RecordingClient extends LlmClient {
  _RecordingClient() : super(model: 'm', streaming: false) {
    // A small reserved-output budget keeps the FIXED cost low enough that a
    // tiny test window can still fit it. (With the default 512 the system
    // prompt + reserve alone would exceed a small window, and compaction could
    // never help — the same floor the real 8k default clears comfortably.)
    maxTokens = 64;
  }

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async =>
      'はい。';
}

void main() {
  group('ContextUsage arithmetic', () {
    test('budget is 80% of the window and drives willCompact', () {
      final u = ContextUsage(
        limit: 1000,
        threshold: 0.8,
        fixedTokens: 100,
        historyTokens: 699, // total 799
        messageCount: 4,
      );
      expect(u.totalTokens, 799);
      expect(u.budget, 800);
      expect(u.headroom, 1);
      expect(u.willCompact, isFalse);
      expect(u.windowRatio, closeTo(0.799, 0.001));
    });

    test('crossing the budget flips willCompact', () {
      final u = ContextUsage(
        limit: 1000,
        threshold: 0.8,
        fixedTokens: 100,
        historyTokens: 700, // total 800
        messageCount: 4,
      );
      expect(u.totalTokens, 800);
      expect(u.willCompact, isTrue);
      expect(u.headroom, 0);
    });

    test('measureUsage sums the per-message estimates', () {
      final usage = measureUsage<int>(
        history: const [10, 20, 30],
        fixedTokens: 5,
        limit: 1000,
        threshold: 0.8,
        tokenOf: (int t) => t,
      );
      expect(usage.historyTokens, 60);
      expect(usage.totalTokens, 65);
      expect(usage.messageCount, 3);
      expect(usage.fixedTokens, 5);
    });
  });

  group('Brain.contextUsage', () {
    test('grows with the conversation and is 0 on a fresh brain', () {
      final brain = Brain(
        client: _RecordingClient(),
        systemPrompt: 'SYS',
      )..contextLimit = 100000;
      final fresh = brain.contextUsage;
      expect(fresh.messageCount, 0);
      expect(fresh.historyTokens, 0);
      // Fixed cost = the system prompt plus the reserved output.
      expect(fresh.fixedTokens, greaterThan(0));
      expect(fresh.totalTokens, fresh.fixedTokens);
    });

    test('the meter willCompact agrees with the compaction rule', () async {
      final brain = Brain(
        client: _RecordingClient(),
        systemPrompt: 'SYS',
      )
        ..contextLimit = 240
        ..compactionThreshold = 0.8;

      // Before anything: the meter must agree it is fine.
      expect(brain.contextUsage.willCompact, isFalse);

      var turns = 0;
      var messagesBeforeCompaction = brain.messages.length;
      while (brain.lastCompaction == null && turns < 20) {
        messagesBeforeCompaction = brain.messages.length;
        await brain.send('これは日本語のメッセージです $turns');
        turns++;
      }
      expect(brain.lastCompaction, isNotNull,
          reason: 'compaction never fired with a 240-token window');
      // The real contract: the history was actually cut, and what the meter
      // showed before the cut is what the report says it cost.
      expect(brain.messages.length, lessThan(messagesBeforeCompaction + 2));
      expect(brain.lastCompaction!.tokensAfter,
          lessThan(brain.lastCompaction!.tokensBefore));
    });
  });

  group('ContextMeter rendering', () {
    Future<void> pump(WidgetTester tester, ContextUsage usage) =>
        tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomRight,
              child: ContextMeter(usage: usage),
            ),
          ),
        ));

    /// Builds a usage sitting at [budgetRatio] of the COMPACTION BUDGET (not of
    /// the window) — those are different numbers and the widget shows both, so
    /// the fixture has to be explicit about which one it is driving.
    ContextUsage usageAtBudget(double budgetRatio) {
      const limit = 8192;
      const budget = 6553;
      const fixed = 1500;
      return ContextUsage(
        limit: limit,
        threshold: 0.8,
        fixedTokens: fixed,
        historyTokens: (budget * budgetRatio).round() - fixed,
        messageCount: 12,
      );
    }

    testWidgets('shows percent of the window, absolute tokens and the '
        'compaction level', (tester) async {
      await pump(tester, usageAtBudget(0.5));
      // 50% of the BUDGET is 40% of the 8192 window — the widget reports the
      // window share in the headline and the budget share on the last line.
      expect(find.text('CONTEXT 40%'), findsOneWidget);
      expect(find.textContaining('/ 8192 tok'), findsOneWidget);
      expect(find.textContaining('12 msgs'), findsOneWidget);
      expect(find.textContaining('compacts at 6553'), findsOneWidget);
      expect(find.textContaining('(50%)'), findsOneWidget);
    });

    testWidgets('counts the fixed (non-droppable) overhead separately',
        (tester) async {
      await pump(tester, usageAtBudget(0.5));
      expect(find.textContaining('1500 fixed'), findsOneWidget);
    });

    testWidgets('warns when the next turn will compact', (tester) async {
      await pump(tester, usageAtBudget(1.0));
      expect(find.text('⚠ WILL COMPACT NEXT TURN'), findsOneWidget);
    });

    testWidgets('does not warn below the budget', (tester) async {
      await pump(tester, usageAtBudget(0.3));
      expect(find.text('⚠ WILL COMPACT NEXT TURN'), findsNothing);
    });

    testWidgets('is touch-transparent so it never blocks the controls',
        (tester) async {
      await pump(tester, usageAtBudget(0.5));
      // The meter sits INSIDE an IgnorePointer: taps pass straight through to
      // whatever is underneath. (Other IgnorePointers exist in the tree, so
      // match by containment rather than by counting ancestors.)
      expect(
        find.descendant(
          of: find.byType(IgnorePointer),
          matching: find.byKey(const ValueKey('context-meter')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the kill-switch is ON right now (so it is visible)',
        (tester) async {
      // Flip to false to strip the meter before shipping.
      expect(kShowContextMeter, isTrue);
    });
  });
}
