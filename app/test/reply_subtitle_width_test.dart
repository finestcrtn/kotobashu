// Pins the layout property the replay-button placement depends on.
//
// Regression: the speaker button appeared stranded at the far left of the
// screen with a wide gap before the LLM-A card. Cause: ReplySubtitles wraps its
// card in an internal `Center`, which EXPANDS to any loose max width and then
// centres the (capped) card inside itself. So given only a loose constraint —
// Expanded or Flexible — the card floats centred while a sibling button stays
// pinned to the row's start.
//
// The fix in chat_page is to hand the card a TIGHT width, which leaves the
// internal Centre nothing to distribute. These tests document both halves of
// that behaviour so the composition is not "simplified" back into a gap.
//
// Note the geometry: ReplySubtitles also carries a 20px horizontal gutter
// INSIDE its box, so the visible card is always ~40px narrower than the box and
// its visible left edge sits 20px inside. chat_page relies on that gutter as
// the visual separation between the round button and the bubble.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/reply_subtitle.dart';

/// Horizontal gutter ReplySubtitles applies inside its own box.
const kInnerGutter = 20.0;

Finder _card() => find.descendant(
      of: find.byType(ReplySubtitles),
      matching: find.byType(Container),
    );

void main() {
  testWidgets('TIGHT width: the box is filled, no inner float',
      (tester) async {
    const w = 300.0;
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: w, child: _Subtitles())),
      ),
    ));
    expect(tester.getSize(find.byType(ReplySubtitles)).width, w);
    // Visible card is inset by the internal gutter, but it fills the rest.
    expect(tester.getSize(_card()).width, w - 2 * kInnerGutter);
  });

  testWidgets('LOOSE width + cap: the box is filled but the card FLOATS, '
      'centred inside it — this is the bug the tight width avoids',
      (tester) async {
    const box = 600.0;
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Center(
          // Loose constraint: the child may use anything up to 600.
          child: SizedBox(width: box, child: _Subtitles(maxWidth: 300)),
        ),
      ),
    ));
    expect(tester.getSize(find.byType(ReplySubtitles)).width, box);
    // Card took the 300 cap and centred itself, leaving 150px of slack on the
    // left — so a button at the box's left edge ends up 150px away from it.
    final cardLeft = tester.getTopLeft(_card()).dx;
    final boxLeft = tester.getTopLeft(find.byType(ReplySubtitles)).dx;
    expect(cardLeft - boxLeft, greaterThan(100));
  });

  testWidgets('a left sibling sits flush against a TIGHT-width card box',
      (tester) async {
    const boxW = 300.0;
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 44, height: 44, child: _Button()),
              SizedBox(
                width: boxW,
                child: ReplySubtitles(
                  sentences: const ['はい、元気です。'],
                  maxWidth: boxW,
                  fontSize: 22,
                  minHeight: 110,
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    final button = tester.getRect(find.byType(_Button));
    final boxRect = tester.getRect(find.byType(ReplySubtitles));
    // Boxes are adjacent: the button is glued to the card's box.
    expect(boxRect.left - button.right, closeTo(0, 0.5));
    // And the visible bubble starts one gutter in, which is the visual gap the
    // user actually sees between the round button and the card.
    final cardLeft = tester.getTopLeft(_card()).dx;
    expect(cardLeft - button.right, closeTo(kInnerGutter, 0.5));
  });

  // ── Shrink-to-fit ────────────────────────────────────────────────────────
  // User report: a short reply still produced a very wide bubble. The
  // composition chat_page uses is IntrinsicWidth + ConstrainedBox(maxWidth),
  // because ReplySubtitles fills whatever width it is given.

  Widget shrinkToFit(String sentence, double screenW) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: IntrinsicWidth(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: screenW * 0.72),
                child: ReplySubtitles(
                  sentences: [sentence],
                  maxWidth: double.infinity,
                  fontSize: 22,
                  minHeight: 110,
                ),
              ),
            ),
          ),
        ),
      );

  testWidgets('SHORT text: the bubble shrinks to the text, not to the cap',
      (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(shrinkToFit('はい。', 800));
    final w = tester.getSize(find.byType(ReplySubtitles)).width;
    expect(w, lessThan(800 * 0.72),
        reason: 'a three-character reply must not get a 576px bubble');
    // Still a sensible little bubble, not a sliver.
    expect(w, greaterThan(60));
  });

  testWidgets('LONG text: the bubble is capped at the measure and wraps',
      (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const long = '昨日友達と一緒に映画館に行って、美味しいもの食べてJpaRealmongodbを勉強しました';
    await tester.pumpWidget(shrinkToFit(long, 800));
    final size = tester.getSize(find.byType(ReplySubtitles));
    expect(size.width, closeTo(800 * 0.72, 1));
    // Wrapped onto more than one line rather than one very long line.
    expect(size.height, greaterThan(110));
  });

  testWidgets('a longer reply grows the bubble monotonically', (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(shrinkToFit('はい。', 800));
    final narrow = tester.getSize(find.byType(ReplySubtitles)).width;
    await tester.pumpWidget(shrinkToFit('今日はとてもいい天気でした。', 800));
    final wider = tester.getSize(find.byType(ReplySubtitles)).width;
    expect(wider, greaterThan(narrow));
  });
}

class _Subtitles extends StatelessWidget {
  const _Subtitles({this.maxWidth});
  final double? maxWidth;

  @override
  Widget build(BuildContext context) => ReplySubtitles(
        sentences: const ['はい、元気です。'],
        maxWidth: maxWidth,
        fontSize: 22,
        minHeight: 110,
      );
}

class _Button extends StatelessWidget {
  const _Button();
  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0x33000000), child: SizedBox.expand());
}
