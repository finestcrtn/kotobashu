// Small source-level pins for UI affordances that need no real model to
// render: the settings gear, the tap-to-translate hint, and the one-time
// "first reply is slower" notice on a brand-new chat.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String chat;

  setUp(() {
    chat = File('lib/src/features/chat/chat_page.dart').readAsStringSync();
  });

  test('the app bar settings button uses a gear, not an overflow icon', () {
    expect(chat, contains("Icon(Icons.settings_outlined, size: 20)"));
    expect(chat, isNot(contains('Icons.more_vert_rounded')));
    expect(chat, contains("tooltip: 'Settings'"));
  });

  test('duplicate tutorial hints stay out of the main column', () {
    expect(chat, isNot(contains('Tap a word to see its translation.')));
    expect(chat, isNot(contains('Tap to see messages')));
    // History keeps its real entry point in the unified header instead.
    expect(chat, contains("ValueKey('messages-history-button')"));
  });

  test('the slow-first-reply explanation is persistent, not a toast', () {
    expect(
      chat,
      contains('The first reply takes longer. The next ones are much faster.'),
    );
    expect(chat, contains('_buildFirstReplyHint'));
    // It lives in the main column ABOVE the "Thinking..." status pill and
    // shares the word-lookup hint's styling.
    expect(chat, contains('if (_speakMode == SpeakMode.thinking) ...['));
    expect(chat, contains('_buildFirstReplyHint(cs),'));
  });

  test('the big button is driven by the thinking mode', () {
    expect(chat, contains('SpeakButton(mode: _speakMode'));
    expect(chat, contains('_speakMode = SpeakMode.thinking'));
    final button = File('lib/src/features/chat/speak_button.dart')
        .readAsStringSync();
    expect(button, contains('SpeakMode.thinking => \'Thinking\''));
    expect(button, contains('_paintDots(canvas, cx, cy, size)'));
  });
}
