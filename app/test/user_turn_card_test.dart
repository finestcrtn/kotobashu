import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/correct_reply.dart';
import 'package:kotoba/src/features/chat/user_turn_card.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  List<TextSpan> spansOf(WidgetTester tester) {
    final out = <TextSpan>[];
    for (final rt in tester.widgetList<RichText>(find.byType(RichText))) {
      void walk(InlineSpan? s) {
        if (s is TextSpan) {
          out.add(s);
          s.children?.forEach(walk);
        }
      }

      walk(rt.text);
    }
    return out;
  }

  testWidgets('correction: red strike + green inject + explanations',
      (tester) async {
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: '寿司を好きです。',
      correction: UserCorrection(
        corrected: '寿司が好きです。',
        explanations: ['が with 好き.'],
        hasMistakes: true,
      ),
    )));
    await tester.pumpAndSettle();

    final spans = spansOf(tester);
    // Wrong part struck through red.
    expect(
        spans.any((s) =>
            s.text == 'を' &&
            s.style?.decoration == TextDecoration.lineThrough &&
            s.style?.decorationColor == kMistakeColor),
        isTrue);
    // Corrected part injected green.
    expect(
        spans.any((s) => s.text == 'が' && s.style?.color == kFixColor),
        isTrue);
    // Explanation bubble present.
    expect(find.text('が with 好き.'), findsOneWidget);
    // No "good" tick on a corrected turn.
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('checked-clean shows the good tick', (tester) async {
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: '学生です。',
      correction: UserCorrection(
        corrected: '学生です。',
        explanations: const [],
        hasMistakes: false,
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.text('学生です。'), findsOneWidget);
  });

  testWidgets('unchecked (no correction) → plain bubble, NO tick', (tester) async {
    // Regression: the old card ticked every message even without a check.
    await tester.pumpWidget(wrap(const UserTurnCard(text: '学生です。')));
    await tester.pumpAndSettle();
    expect(find.text('学生です。'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('degenerate diff degrades to plain, no tick', (tester) async {
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: '学生です。',
      correction: UserCorrection(
        corrected: '学生です。',
        explanations: const [],
        hasMistakes: true,
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text('学生です.'), findsNothing);
    expect(find.text('学生です。'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
  });

  testWidgets('unchanged rewrite still shows the explanation', (tester) async {
    // The exact logged failure: the model reported a mistake but echoed the
    // message unchanged. "Checked" must not sit over a bubble with no feedback.
    const note = 'The particle を should be に when indicating a direction or '
        'destination of movement.';
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: '本を売きません',
      correction: UserCorrection(
        corrected: '本を売きません',
        explanations: const [note],
        hasMistakes: true,
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text('本を売きません'), findsOneWidget);
    expect(find.text(note), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    final spans = spansOf(tester);
    expect(
      spans.any((s) =>
          s.style?.decoration == TextDecoration.lineThrough ||
          s.style?.color == kFixColor),
      isFalse,
      reason: 'no invented red/green diff for an unchanged rewrite',
    );
  });

  testWidgets('multiple mistakes → EVERY explanation is rendered',
      (tester) async {
    // The headline requirement: a message with 3 errors must surface 3
    // explanations, not just the first one.
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: '昨日 cinema 行く、私は学生です。',
      correction: UserCorrection(
        corrected: '昨日映画館に行きます、私は学生です。',
        explanations: const [
          'cinema should be written in Japanese as 映画館.',
          '行く is the plain form; the present tense needs 行きます.',
          '私は marks the speaker as the topic — fine here.',
        ],
        hasMistakes: true,
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('cinema should be written in Japanese as 映画館.'),
        findsOneWidget);
    expect(find.text('行く is the plain form; the present tense needs 行きます.'),
        findsOneWidget);
    expect(find.text('私は marks the speaker as the topic — fine here.'),
        findsOneWidget);
  });

  testWidgets('blank explanations are dropped, not shown as empty bullets',
      (tester) async {
    await tester.pumpWidget(wrap(const UserTurnCard(
      text: '寿司を好きです。',
      correction: UserCorrection(
        corrected: '寿司が好きです。',
        explanations: const ['', '   ', 'が with 好き.'],
        hasMistakes: true,
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text('が with 好き.'), findsOneWidget);
  });
}