// The tool is a small window over the chat, not another bubble. These tests pin
// the phase presentation (translate → translating → translation → explaining →
// explanation), the manual explain button, the "use in conversation" action and
// the close/cancel seam in the chat page.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';
import 'package:kotoba/src/features/lookup/word_resolver.dart';
import 'package:kotoba/src/features/chat/how_to_say_popup.dart';

class _TestResolver extends WordResolver {
  @override
  LookupResult? resolveSync(String text, int tapIndex) =>
      LookupResult(source: '鍋', start: 2, end: 4, entries: const []);

  @override
  Future<LookupResult?> resolveAsync(String text, int tapIndex) async =>
      resolveSync(text, tapIndex);
}

typedef _Builder = Widget Function({
  required HowToSayPhase phase,
  required bool autoExplain,
  required String? translation,
  required String? explanation,
  required VoidCallback onClose,
  required VoidCallback onTranslate,
  required VoidCallback onExplain,
  required VoidCallback onUse,
  required VoidCallback onMic,
  WordResolver? lookupEngine,
  void Function(LookupResult, Rect, Offset, String)? onLookup,
  VoidCallback? onMissedTap,
  void Function(String, Rect, Offset, String)? onLookupPending,
});

void main() {
  final controller = TextEditingController();
  final focus = FocusNode();

  _Builder buildPopup(WidgetTester tester) =>
      ({
        required phase,
        required autoExplain,
        required translation,
        required explanation,
        required onClose,
        required onTranslate,
        required onExplain,
        required onUse,
        required onMic,
        lookupEngine,
        onLookup,
        onMissedTap,
        onLookupPending,
      }) => MaterialApp(
        home: Scaffold(
          body: HowToSayPopup(
            nativeLanguageName: 'Russian',
            targetLanguageName: 'Japanese',
            controller: controller,
            focusNode: focus,
            phase: phase,
            autoExplain: autoExplain,
            listening: false,
            translation: translation,
            explanation: explanation,
            onClose: onClose,
            onTranslate: onTranslate,
            onExplain: onExplain,
            onUse: onUse,
            onMic: onMic,
            lookupEngine: lookupEngine,
            onLookup: onLookup,
            onMissedTap: onMissedTap,
            onLookupPending: onLookupPending,
          ),
        ),
      );

  testWidgets('the idle window has an input, mic, translate button and close', (
    tester,
  ) async {
    var closed = 0;
    var translated = 0;
    var mic = 0;
    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.idle,
        autoExplain: true,
        translation: null,
        explanation: null,
        onClose: () => closed++,
        onTranslate: () => translated++,
        onExplain: () {},
        onUse: () {},
        onMic: () => mic++,
      ),
    );

    expect(find.text('How to say that'), findsOneWidget);
    expect(find.byKey(const ValueKey('how-to-say-input')), findsOneWidget);
    expect(find.byKey(const ValueKey('how-to-say-mic')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('how-to-say-translate-button')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('how-to-say-close')), findsOneWidget);
    expect(
      find.text('Say it in Russian — see it in Japanese.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('how-to-say-close')));
    expect(closed, 1);
    await tester.tap(find.byKey(const ValueKey('how-to-say-mic')));
    expect(mic, 1, reason: 'the mic must be tappable inside the popup');
    await tester.tap(find.byKey(const ValueKey('how-to-say-translate-button')));
    expect(translated, 1);
  });

  testWidgets('translating shows its spinner; translation shows use action', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.translating,
        autoExplain: true,
        translation: null,
        explanation: null,
        onClose: () {},
        onTranslate: () {},
        onExplain: () {},
        onUse: () {},
        onMic: () {},
      ),
    );
    expect(
      find.byKey(const ValueKey('how-to-say-translating')),
      findsOneWidget,
    );
    expect(find.text('Translating…'), findsOneWidget);

    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.translated,
        autoExplain: true,
        translation: '今日は鍋を作りたいです。',
        explanation: null,
        onClose: () {},
        onTranslate: () {},
        onExplain: () {},
        onUse: () {},
        onMic: () {},
      ),
    );
    expect(
      find.byKey(const ValueKey('how-to-say-translation')),
      findsOneWidget,
    );
    expect(find.text('今日は鍋を作りたいです。'), findsOneWidget);
    expect(find.byKey(const ValueKey('how-to-say-explaining')), findsOneWidget);
    expect(find.byKey(const ValueKey('how-to-say-use-button')), findsOneWidget);
  });

  testWidgets('auto-explain off shows the manual button instead', (
    tester,
  ) async {
    var explained = 0;
    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.translated,
        autoExplain: false,
        translation: '今日は鍋を作りたいです。',
        explanation: null,
        onClose: () {},
        onTranslate: () {},
        onExplain: () => explained++,
        onUse: () {},
        onMic: () {},
      ),
    );
    expect(find.byKey(const ValueKey('how-to-say-explaining')), findsNothing);
    final button = find.byKey(const ValueKey('how-to-say-explain-button'));
    expect(button, findsOneWidget);
    await tester.tap(button);
    expect(explained, 1);

    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.explained,
        autoExplain: false,
        translation: '今日は鍋を作りたいです。',
        explanation: '今日は = today. は marks the topic.',
        onClose: () {},
        onTranslate: () {},
        onExplain: () {},
        onUse: () {},
        onMic: () {},
      ),
    );
    expect(
      find.byKey(const ValueKey('how-to-say-explanation')),
      findsOneWidget,
    );
    expect(find.text('今日は = today. は marks the topic.'), findsOneWidget);
  });

  testWidgets('the use action sends the translation into the conversation', (
    tester,
  ) async {
    var used = 0;
    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.explained,
        autoExplain: true,
        translation: '今日は鍋を作りたいです。',
        explanation: ' краткое объяснение',
        onClose: () {},
        onTranslate: () {},
        onExplain: () {},
        onUse: () => used++,
        onMic: () {},
      ),
    );
    await tester.tap(find.byKey(const ValueKey('how-to-say-use-button')));
    expect(used, 1);
  });

  testWidgets('manual explain shows the explaining spinner too', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.explaining,
        autoExplain: false,
        translation: '今日は鍋を作りたいです。',
        explanation: null,
        onClose: () {},
        onTranslate: () {},
        onExplain: () {},
        onUse: () {},
        onMic: () {},
      ),
    );
    expect(find.byKey(const ValueKey('how-to-say-explaining')), findsOneWidget);
    expect(find.text('Explaining…'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('how-to-say-explain-button')),
      findsNothing,
    );
  });

  testWidgets('the mic is tappable through the overlay hit-test stack', (
    tester,
  ) async {
    var mic = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: const SizedBox(),
                ),
              ),
              Positioned.fill(
                child: Center(
                  child: SingleChildScrollView(
                    child: GestureDetector(
                      onTap: () {},
                      child: HowToSayPopup(
                        nativeLanguageName: 'Russian',
                        targetLanguageName: 'Japanese',
                        controller: controller,
                        focusNode: focus,
                        phase: HowToSayPhase.idle,
                        autoExplain: true,
                        listening: false,
                        onClose: () {},
                        onTranslate: () {},
                        onExplain: () {},
                        onUse: () {},
                        onMic: () => mic++,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('how-to-say-mic')));
    expect(mic, 1, reason: 'the outside tap guard must not swallow the mic');
  });

  testWidgets('words in the translation can be looked up', (tester) async {
    var lookups = 0;
    await tester.pumpWidget(
      buildPopup(tester)(
        phase: HowToSayPhase.translated,
        autoExplain: false,
        translation: '今日は鍋を作りたいです。',
        explanation: null,
        onClose: () {},
        onTranslate: () {},
        onExplain: () {},
        onUse: () {},
        onMic: () {},
        lookupEngine: _TestResolver(),
        onLookup: (_, __, ___, ____) => lookups++,
      ),
    );
    await tester.tap(find.text('今日は鍋を作りたいです。'));
    await tester.pump();
    expect(lookups, 1, reason: 'translated text is a lookup target');
  });

  test('the chat page opens the window, force-stops on close, and sends via _sendText', () {
    final page = File('lib/src/features/chat/chat_page.dart')
        .readAsStringSync();
    expect(page, contains("ValueKey('how-to-say-button')"));
    expect(page, contains('Icons.help_outline'));
    expect(page, contains("'how to say',"));
    // The label is a sibling under a fixed-size button, so it cannot widen it
    // and push the speak button off centre.
    final buttonStart = page.indexOf("ValueKey('how-to-say-button')");
    final buttonEnd = page.indexOf("'how to say',");
    expect(buttonEnd, greaterThan(buttonStart));
    final buttonBlock = page.substring(buttonStart, buttonEnd);
    expect(buttonBlock, contains('width: 54'));
    expect(buttonBlock, contains('height: 38'));
    expect(page, contains('void _openHowToSay()'));
    expect(page, contains('Overlay.of(context).insert(_howToSayOverlay!)'));
    expect(page, contains('Future<void> _closeHowToSay() async'));
    // Force-stop is the same seam as Undo, not just a visual hide.
    final closeStart = page.indexOf('Future<void> _closeHowToSay() async');
    final closeEnd = page.indexOf('void _resetHowToSayState()');
    expect(closeEnd, greaterThan(closeStart));
    expect(
      page.substring(closeStart, closeEnd),
      contains('_tools.cancelAll()'),
    );
    // The translation becomes an ordinary user turn.
    final useStart = page.indexOf(
      'Future<void> _useHowToSayTranslation() async',
    );
    expect(page.substring(useStart), contains('await _sendText(translation)'));
    // Native-only microphone for the tool.
    expect(page, contains('forcedLanguage: _configuredPair.native_'));
    // The window's text is a lookup target, wired to the page's own resolver.
    expect(page, contains('lookupEngine: _lookupResolver'));
    // The overlay must only ever be built for a window the user opened; without
    // this guard any unrelated setState (e.g. a settings switch) popped the
    // tool open.
    expect(page, contains('if (!_howToSayOpen || !mounted) return;'));
    expect(page, contains('_howToSayOpen = true;'));
  });
}
