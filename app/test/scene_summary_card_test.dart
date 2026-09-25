import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/compaction/scene_reviewer.dart';
import 'package:kotoba/src/features/chat/scene_summary_card.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  const reportWithErrors = SceneReport(
    spokenWrap: 'よくできました！',
    errors: [
      SceneError(
        said: 'いきますます',
        shouldSay: 'いきます',
        why: 'Incorrect verb form',
        topic: 'greeting',
      ),
      SceneError(
        said: 'お会計をしてください',
        shouldSay: 'お会計をお願いします',
        why: 'More natural request',
        topic: 'transaction',
      ),
    ],
    strengths: ['丁寧でした！', '質問が良かった'],
    nextProposal: '次はレストランの注文を練習しようか？',
    nextScene: 'cafe_barista',
  );

  const cleanReport = SceneReport(
    spokenWrap: 'とてもスムーズでした！',
    nextProposal: 'もう少し難しくしようか？',
    nextScene: 'shopping_clothes',
  );

  testWidgets('renders wrap, errors, strengths and an offer', (tester) async {
    await tester.pumpWidget(wrap(const SceneSummaryCard(
      report: reportWithErrors,
      onPractice: _noop,
      onDismiss: _noop,
    )));
    await tester.pumpAndSettle();

    expect(find.text('Session review'), findsOneWidget);
    expect(find.text('よくできました！'), findsOneWidget);
    // Error rows: struck "said" then "should_say".
    expect(find.textContaining('いきますます', findRichText: true), findsOneWidget);
    expect(find.textContaining('お会計をお願いします', findRichText: true), findsOneWidget);
    expect(find.text('Incorrect verb form'), findsOneWidget);
    expect(find.text('greeting'), findsOneWidget);
    // Strengths chips.
    expect(find.text('丁寧でした！'), findsOneWidget);
    // Offer.
    expect(find.text('Next up: cafe_barista'), findsOneWidget);
    expect(find.text('Practice'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
  });

  testWidgets('clean report shows a positive badge and no error rows',
      (tester) async {
    await tester.pumpWidget(wrap(const SceneSummaryCard(
      report: cleanReport,
      onPractice: _noop,
      onDismiss: _noop,
    )));
    await tester.pumpAndSettle();

    expect(find.text('No real mistakes this time — nice work!'), findsOneWidget);
    expect(find.textContaining('いきますます', findRichText: true), findsNothing);
  });

  testWidgets('Practice and Not now fire their callbacks', (tester) async {
    var practiced = false;
    var dismissed = false;
    await tester.pumpWidget(wrap(SceneSummaryCard(
      report: reportWithErrors,
      onPractice: () => practiced = true,
      onDismiss: () => dismissed = true,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Practice'));
    expect(practiced, isTrue);

    await tester.tap(find.text('Not now'));
    expect(dismissed, isTrue);
  });

  testWidgets('no next scene renders a dismiss-only footer', (tester) async {
    var dismissed = false;
    await tester.pumpWidget(wrap(SceneSummaryCard(
      report: const SceneReport(
        spokenWrap: 'おしまい！',
        nextProposal: '続ける？',
      ),
      onDismiss: () => dismissed = true,
    )));
    await tester.pumpAndSettle();

    expect(find.text('Continue talking'), findsOneWidget);
    expect(find.text('Practice'), findsNothing);

    await tester.tap(find.text('Continue talking'));
    expect(dismissed, isTrue);
  });

  testWidgets('mistakes summary offers "Drill these mistakes" → switches to '
      'learn (callback fires)', (tester) async {
    var drilled = false;
    await tester.pumpWidget(wrap(SceneSummaryCard(
      report: reportWithErrors,
      onDrill: () => drilled = true,
      onDismiss: _noop,
    )));
    await tester.pumpAndSettle();

    expect(find.text('Drill these mistakes'), findsOneWidget);
    await tester.tap(find.text('Drill these mistakes'));
    expect(drilled, isTrue);
  });

  testWidgets('clean summary has no drill button', (tester) async {
    await tester.pumpWidget(wrap(const SceneSummaryCard(
      report: cleanReport,
      onDismiss: _noop,
    )));
    await tester.pumpAndSettle();
    expect(find.text('Drill these mistakes'), findsNothing);
  });
}

void _noop() {}