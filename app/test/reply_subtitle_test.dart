import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/reply_subtitle.dart';

void main() {
  const sentences = ['こんにちは。', '調子はどうですか？', '元気です。'];

  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('shows the full reply text joined into one block', (tester) async {
    await tester.pumpWidget(wrap(const ReplySubtitles(
      sentences: sentences,
    )));
    expect(find.text('こんにちは。調子はどうですか？元気です。'), findsOneWidget);
  });

  testWidgets('a translated reply (single-element list) renders in full',
      (tester) async {
    await tester.pumpWidget(wrap(const ReplySubtitles(
      sentences: ['Hello. How are you? I am fine.'],
    )));
    expect(find.text('Hello. How are you? I am fine.'), findsOneWidget);
    expect(find.byType(Text), findsOneWidget);
  });

  testWidgets('a new sentence list replaces the displayed text (translate flip)',
      (tester) async {
    await tester.pumpWidget(wrap(const ReplySubtitles(
      sentences: sentences,
    )));
    expect(find.text('こんにちは。調子はどうですか？元気です。'), findsOneWidget);

    await tester.pumpWidget(wrap(const ReplySubtitles(
      sentences: ['Hello. How are you? I am fine.'],
    )));
    expect(find.text('Hello. How are you? I am fine.'), findsOneWidget);
    expect(find.text('こんにちは。調子はどうですか？元気です。'), findsNothing);
  });

  testWidgets('a long reply wraps to multiple lines instead of one',
      (tester) async {
    const longSentence =
        'これはとても長い返信の文で、画面の幅を超えるくらいの内容なので必ず折り返されます。';
    await tester.pumpWidget(wrap(ReplySubtitles(
      sentences: [longSentence],
      maxWidth: 200,
    )));
    final text = tester.widget<Text>(find.byType(Text));
    expect(text.maxLines, isNull); // wraps freely
    expect(text.data, longSentence);
  });

  testWidgets('empty sentences render a min-height placeholder without crash',
      (tester) async {
    await tester.pumpWidget(wrap(const ReplySubtitles(
      sentences: [],
      minHeight: 110,
    )));
    expect(tester.getSize(find.byType(ReplySubtitles)).height, 110);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('text is centered inside the card', (tester) async {
    await tester.pumpWidget(wrap(const ReplySubtitles(
      sentences: ['こんにちは。'],
    )));
    final text = tester.widget<Text>(find.text('こんにちは。'));
    expect(text.textAlign, TextAlign.center);
  });

  testWidgets('whitespace-only sentences render the placeholder too',
      (tester) async {
    await tester.pumpWidget(wrap(const ReplySubtitles(
      sentences: ['   ', ''],
      minHeight: 110,
    )));
    expect(tester.getSize(find.byType(ReplySubtitles)).height, 110);
  });
}