import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/suggested_replies.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('empty list hides the bar entirely', (tester) async {
    await tester.pumpWidget(wrap(const SuggestedReplies(replies: [])));
    expect(find.byType(SuggestedReplies), findsOneWidget);
    expect(find.textContaining('Try saying'), findsNothing);
  });

  testWidgets('renders every suggested reply as a chip', (tester) async {
    await tester.pumpWidget(wrap(const SuggestedReplies(
      replies: ['うん、行こう！', 'いいね。', 'ちょっと待って。'],
    )));
    await tester.pumpAndSettle();
    expect(find.text('うん、行こう！'), findsOneWidget);
    expect(find.text('いいね。'), findsOneWidget);
    expect(find.text('ちょっと待って。'), findsOneWidget);
  });

  testWidgets('caps the visible chips at 4', (tester) async {
    await tester.pumpWidget(wrap(const SuggestedReplies(
      replies: ['A', 'B', 'C', 'D', 'E'],
    )));
    await tester.pumpAndSettle();
    expect(find.text('E'), findsNothing);
  });

  testWidgets('tapping a chip reports it and hides the bar', (tester) async {
    String? selected;
    await tester.pumpWidget(wrap(SuggestedReplies(
      replies: ['うん、行こう！', 'いいね。'],
      onSelect: (s) => selected = s,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.text('いいね。'));
    await tester.pumpAndSettle();

    expect(selected, 'いいね。');
    expect(find.textContaining('Try saying'), findsNothing);
  });

  testWidgets('a fresh reply list re-pops the bar', (tester) async {
    await tester.pumpWidget(wrap(const SuggestedReplies(
      replies: ['まずい。'],
    )));
    await tester.pumpAndSettle();

    await tester.pumpWidget(wrap(const SuggestedReplies(
      replies: ['新しい提案。'],
    )));
    await tester.pumpAndSettle();
    expect(find.text('新しい提案。'), findsOneWidget);
  });

  group('dedupeSuggestions (anti-mirror)', () {
    test('drops chips that repeat the user message', () {
      expect(
        dedupeSuggestions(
          userText: '今日の天気は良いです。',
          replyText: 'いいですね。散歩しませんか？',
          chips: ['今日の天気は良いです。', '散歩しませんか？', '新しい話題にしよう。'],
        ),
        ['散歩しませんか？', '新しい話題にしよう。'],
      );
    });

    test('drops chips that repeat the assistant reply', () {
      expect(
        dedupeSuggestions(
          userText: 'おはよう',
          replyText: 'おはよう！今日はどうする？',
          chips: ['おはよう！今日はどうする？', '予定はまだないよ。'],
        ),
        ['予定はまだないよ。'],
      );
    });

    test('normalizes punctuation/space so near-identical chips are removed', () {
      expect(
        dedupeSuggestions(
          userText: 'こんにちは',
          replyText: '元気？',
          chips: ['こんにちは。', 'こんにちは', '散歩に行こう。'],
        ),
        ['散歩に行こう。'],
      );
    });

    test('dedupes repeated chips and caps at kMaxSuggestedReplies', () {
      final out = dedupeSuggestions(
        userText: 'us',
        replyText: 'rep',
        chips: ['A', 'A', 'B', 'C', 'D', 'E', 'F'],
      );
      expect(out, ['A', 'B', 'C', 'D']);
      expect(out.length, kMaxSuggestedReplies);
    });

    test('keeps fresh suggestions and ignores empty/blanks', () {
      expect(
        dedupeSuggestions(
          userText: 'us',
          replyText: 'rep',
          chips: ['大丈夫です。', '', '   ', 'ありがとう。'],
        ),
        ['大丈夫です。', 'ありがとう。'],
      );
    });
  });
}