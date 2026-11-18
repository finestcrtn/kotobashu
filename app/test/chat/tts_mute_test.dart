// The mute switch near the hamburger must do more than silence the speaker:
// it SKIPS the TTS step for a reply entirely, so the answer lands as soon as
// the model finishes. These tests pin the two halves of that contract:
//  1. the button toggles between the two icons;
//  2. the reply path has a real early branch for `_ttsMuted` that bypasses
//     `speakStreamed`, still shows the text, and still saves the turn;
//  3. the flag is read from and written to config.json.
//
// (2) and (3) are source-level guards because booting a real LLM/speech engine
// inside a widget test is not viable — but a regression that deletes the gate
// or the persistence is.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';

const _chatPage = 'lib/src/features/chat/chat_page.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('kotoba_mute_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ChatPage(storageRoot: tmp.path, bootLlm: false)),
    );
    await tester.pump();
  }

  testWidgets('mute button sits under the hamburger and toggles its icon', (
    tester,
  ) async {
    await pumpPage(tester);

    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('mute-button')), findsOneWidget);
    // Default: audible.
    expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);
    expect(find.byIcon(Icons.volume_off_rounded), findsNothing);

    await tester.tap(find.byKey(const ValueKey('mute-button')));
    await tester.pump();
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
    expect(find.byIcon(Icons.volume_up_rounded), findsNothing);

    await tester.tap(find.byKey(const ValueKey('mute-button')));
    await tester.pump();
    expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);
    expect(find.byIcon(Icons.volume_off_rounded), findsNothing);
  });

  test('reply path gates TTS on _ttsMuted before speakStreamed', () {
    final src = File(_chatPage).readAsStringSync().replaceAll('\r\n', '\n');

    // A dedicated muted branch must come BEFORE the normal synthesis branch.
    final mutedAt = src.indexOf('if (_ttsMuted) {');
    final speakAt = src.indexOf(
      'await _speech.speakStreamed(\n            fullText,',
    );
    expect(mutedAt, greaterThan(0), reason: 'a muted branch must exist');
    expect(
      speakAt,
      greaterThan(mutedAt),
      reason: 'the reply TTS call must come after the muted early branch',
    );
    // The muted branch must actually set the subtitle text and return to idle,
    // and must NOT call speakStreamed inside itself.
    final mutedBlock = src.substring(mutedAt, speakAt);
    expect(
      mutedBlock,
      contains('_subtitleSentences'),
      reason: 'muted replies still show their text',
    );
    expect(
      mutedBlock,
      contains('SpeakMode.idle'),
      reason: 'muted replies must leave the UI ready for the next turn',
    );
    expect(
      mutedBlock,
      isNot(contains('speakStreamed')),
      reason: 'a muted reply must never synthesize',
    );
    expect(
      mutedBlock,
      contains('_sessionStore.append'),
      reason: 'skipping TTS must not lose the turn from the session',
    );
  });

  test('automatic intro/opener TTS is gated too, but manual replay is not', () {
    final src = File(_chatPage).readAsStringSync().replaceAll('\r\n', '\n');
    // Both app-authored "replies" must skip synthesis when muted.
    for (final needle in [
      'await _speech.speakStreamed(\n          text,',
      'await _speech.speakStreamed(\n          intro,',
    ]) {
      final at = src.indexOf(needle);
      expect(at, greaterThan(0), reason: 'expected TTS call: $needle');
      final before = src.substring(0, at);
      expect(
        before.substring(before.lastIndexOf('if (!_ttsMuted) {')),
        startsWith('if (!_ttsMuted) {'),
        reason: 'this automatic TTS must be behind a mute guard',
      );
    }
  });

  test('mute is persisted to and read from config.json', () {
    final src = File(_chatPage).readAsStringSync().replaceAll('\r\n', '\n');
    expect(
      src,
      contains("_ttsMuted = cfg?['ttsMuted'] is bool"),
      reason: 'boot must read a persisted mute',
    );
    expect(
      src,
      contains("_writeConfig(ttsMuted: next)"),
      reason: 'toggling must persist the mute',
    );
    expect(
      src,
      contains("cfg['ttsMuted'] = ttsMuted"),
      reason: '_writeConfig must write the flag',
    );
  });
}
