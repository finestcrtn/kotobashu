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

  test('the main screen explains that words are tappable', () {
    expect(chat, contains('Tap a word to see its translation.'));
    expect(chat, contains('Icons.translate_outlined'));
  });

  test('a brand-new chat explains the slow first reply once', () {
    expect(chat, contains('_firstReplyNoticeShown'));
    expect(
      chat,
      contains('The first reply takes longer. The next ones are much faster.'),
    );
    // The notice is keyed to a chat with no user messages yet.
    expect(chat, contains('!_messages.any((m) => m.isUser)'));
    // And it must reset when a new chat starts, or the next chat loses it.
    expect(chat, contains('_firstReplyNoticeShown = false'));
  });

  test('the big button is driven by the thinking mode', () {
    expect(chat, contains('SpeakButton(mode: _speakMode'));
    expect(chat, contains('_speakMode = SpeakMode.thinking'));
    final button =
        File('lib/src/features/chat/speak_button.dart').readAsStringSync();
    expect(button, contains('SpeakMode.thinking => \'Thinking\''));
    expect(button, contains('_paintDots(canvas, cx, cy, size)'));
  });
}
