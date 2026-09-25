import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/json_reply.dart';
import 'package:kotoba/src/features/chat/user_turn_card.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  group('findMistakeSpan', () {
    test('locates the first occurrence', () {
      final span = findMistakeSpan('パンの食べます が好き', 'パンの食べます')!;
      expect(span.before, isEmpty);
      expect(span.mistake, 'パンの食べます');
      expect(span.after, ' が好き');
    });

    test('null for empty or absent mistake', () {
      expect(findMistakeSpan('こんにちは', ''), isNull);
      expect(findMistakeSpan('こんにちは', 'ありません'), isNull);
    });
  });

  StructuredReply correction({String? mistake, String? better}) =>
      StructuredReply(
        speechText: 'いいね。',
        hasCorrection: true,
        userMistake: mistake,
        betterPhrase: better,
        explanation: 'の replaces を before 食べます.',
        suggestedReplies: const [],
      );

  testWidgets('correction: strike + replacement + explanation render',
      (tester) async {
    await tester.pumpWidget(wrap(UserTurnCard(
      text: 'パンの食べます',
      structured: correction(mistake: 'パンの食べます', better: 'パンを食べます'),
    )));
    await tester.pumpAndSettle();

    expect(
        find.textContaining('パン', findRichText: true), findsWidgets);
    expect(find.textContaining('パンを食べます', findRichText: true), findsOneWidget);
    expect(
        find.textContaining('の replaces を', findRichText: true), findsOneWidget);
  });

  testWidgets('invalid correction data degrades to a plain bubble with the '
      'explanation intact', (tester) async {
    // hasCorrection but the mistake is not a substring of the message.
    await tester.pumpWidget(wrap(UserTurnCard(
      text: '私は元気です',
      structured: correction(mistake: '全然ない', better: '元気だよ'),
    )));
    await tester.pumpAndSettle();
    expect(find.text('私は元気です'), findsOneWidget);
    expect(find.textContaining('の replaces'), findsOneWidget);
  });

  testWidgets('no correction on a conversation turn shows the good check',
      (tester) async {
    await tester.pumpWidget(wrap(UserTurnCard(
      text: '元気です。',
      structured: const StructuredReply(
        speechText: 'いいね。',
        hasCorrection: false,
        suggestedReplies: ['ありがとう'],
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.text('元気です。'), findsOneWidget);
  });

  testWidgets('info turns are neutral — no correction markup, no check',
      (tester) async {
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: '「そと」はどういう意味？',
      structured: StructuredReply(
        speechText: '「そと」means outside.',
        turnType: 'info',
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text('「そと」はどういう意味？'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('no structured data → plain bubble', (tester) async {
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: 'こんにちは。',
    )));
    expect(find.text('こんにちは。'), findsOneWidget);
    expect(find.byType(RichText), findsOneWidget);
  });
}