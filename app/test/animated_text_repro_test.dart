import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/animated_text.dart';

void main() {
  String hugeMixed() {
    final jp = 'こんにちは。これは非常に長い日本語の文章です。科学と技術は日々進歩しています。';
    final en = 'This is a very long English sentence to test what happens when the '
        'text is enormous and the widget has to shrink the font to fit. ';
    final buf = StringBuffer();
    for (var i = 0; i < 30; i++) {
      buf.write(i.isEven ? jp : en);
    }
    return buf.toString();
  }

  testWidgets('huge mixed English+Japanese finished message', (tester) async {
    final progress = ValueNotifier<double>(1.0);
    final longText = '${hugeMixed()}こんにちは😊';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 260,
              child: AnimatedText(
                text: longText,
                progress: progress,
                isAnimating: false,
                style: const TextStyle(fontSize: 20, height: 1.6),
              ),
            ),
          ),
        ),
      ),
    );

    final text = tester.widget<Text>(find.byType(Text).first);
    debugPrint('DATA-LEN >>> ${text.data?.length}');
    debugPrint('STYLE >> ${text.style}');

    // The text data must remain the full original message (no U+FFFD, no
    // dangling surrogate), even though it contains an emoji and is huge.
    expect(text.data, longText);
    // No render overflow may occur (elements stay visible).
    expect(tester.takeException(), isNull, reason: 'must not overflow');
  });
}