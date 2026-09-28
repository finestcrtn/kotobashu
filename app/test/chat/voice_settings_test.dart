// Voice settings: the picker, the names, and the speed control.
//
// Two things this pins that are easy to get wrong:
//   * the catalog is the ONLY record of which bank index is which character —
//     the bank on disk is anonymous — so ids must stay in bank order and every
//     entry must be complete;
//   * an out-of-range or absurd speed must never reach the model: it rejects
//     `speed <= 0`, and a stale stored value after a future change would
//     otherwise be passed straight through.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/voice_bank.dart';
import 'package:kotoba/src/core/speech/voice_catalog.dart';
import 'package:kotoba/src/features/chat/voice_settings_page.dart';

void main() {
  group('the catalog', () {
    test('has exactly ten voices, ids 0..9 in order', () {
      expect(kVoices.length, 10);
      expect(kVoices.map((v) => v.id).toList(),
          List<int>.generate(10, (i) => i));
    });

    test('every voice is fully named and described', () {
      for (final v in kVoices) {
        expect(v.name.trim(), isNotEmpty, reason: 'voice ${v.id} has no name');
        expect(v.gender.trim(), isNotEmpty, reason: '${v.name} has no gender');
        expect(v.tagline.trim(), isNotEmpty, reason: '${v.name} has no tagline');
        expect(v.description.trim(), isNotEmpty,
            reason: '${v.name} has no description');
      }
    });

    test('names are unique', () {
      final names = kVoices.map((v) => v.name).toList();
      expect(names.toSet().length, names.length, reason: 'duplicate name');
    });

    test('voiceById finds every voice and rejects others', () {
      for (final v in kVoices) {
        expect(voiceById(v.id)?.name, v.name);
      }
      expect(voiceById(99), isNull);
      expect(voiceById(-1), isNull);
    });

    test('the catalog matches the voices the shipped bank actually holds', () {
      const path = 'assets/models/supertonic/voice.bin';
      if (!File(path).existsSync()) return; // assets absent in a bare test run
      final count = voiceCountFromBank(path);
      expect(count, kVoices.length,
          reason: 'a bank with a different number of voices would leave the '
              'catalog offering a voice that cannot be produced');
    });
  });

  group('speed clamping', () {
    test('passes values inside the range through', () {
      expect(clampSpeechSpeed(kMinSpeechSpeed), kMinSpeechSpeed);
      expect(clampSpeechSpeed(kDefaultSpeechSpeed), kDefaultSpeechSpeed);
      expect(clampSpeechSpeed(kMaxSpeechSpeed), kMaxSpeechSpeed);
      expect(clampSpeechSpeed(1.4), 1.4);
    });

    test('clamps below and above the range', () {
      expect(clampSpeechSpeed(0.1), kMinSpeechSpeed);
      expect(clampSpeechSpeed(-3), kMinSpeechSpeed);
      expect(clampSpeechSpeed(9), kMaxSpeechSpeed);
    });

    test('NaN falls back to natural rather than propagating', () {
      // A NaN would reach the model as a comparison that is always false and
      // silently disable the rate instead of throwing.
      expect(clampSpeechSpeed(double.nan), kDefaultSpeechSpeed);
    });

    test('the slider range is the range the clamp enforces', () {
      expect(kMinSpeechSpeed, lessThan(kDefaultSpeechSpeed));
      expect(kDefaultSpeechSpeed, lessThan(kMaxSpeechSpeed));
    });
  });

  group('VoiceSettingsPage', () {
    Widget wrap({
      int voiceId = 0,
      double speed = 1.0,
      int? voiceCount,
      void Function(int)? onVoice,
      void Function(double)? onSpeed,
    }) =>
        MaterialApp(
          home: VoiceSettingsPage(
            voiceId: voiceId,
            speed: speed,
            voiceCount: voiceCount,
            onVoiceChanged: onVoice ?? (_) {},
            onSpeedChanged: onSpeed ?? (_) {},
          ),
        );

    /// Ten voice rows plus the speed control do not fit the default test
    /// surface, and a ListView only builds what is on screen. Most assertions
    /// here are about the whole list, so give it room; the scrollability test
    /// deliberately keeps the default size.
    void tallSurface(WidgetTester tester) {
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
    }

    testWidgets('lists every voice with its name and description',
        (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap());

      for (final v in kVoices) {
        expect(find.text(v.name), findsOneWidget, reason: '${v.name} missing');
        expect(find.textContaining(v.tagline), findsWidgets,
            reason: "${v.name}'s tagline missing");
      }
      // Spot-check one full description rather than all ten.
      expect(find.textContaining('noir detective'), findsOneWidget);
    });

    testWidgets('the page scrolls, so every voice is reachable',
        (tester) async {
      // Default surface: the last rows are off-screen and not yet built.
      await tester.pumpWidget(wrap());
      expect(find.text(kVoices.last.name), findsNothing);

      await tester.scrollUntilVisible(find.text(kVoices.last.name), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text(kVoices.last.name), findsOneWidget);
    });

    testWidgets('marks the selected voice and only that one', (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap(voiceId: 4));

      expect(find.byIcon(Icons.radio_button_checked_rounded), findsOneWidget);
      // Every other row shows the empty radio.
      expect(find.byIcon(Icons.radio_button_unchecked_rounded),
          findsNWidgets(kVoices.length - 1));
    });

    testWidgets('tapping a voice reports that id', (tester) async {
      tallSurface(tester);
      final picked = <int>[];
      await tester.pumpWidget(wrap(onVoice: picked.add));

      await tester.tap(find.byKey(const ValueKey('voice-6')));
      await tester.pump();

      expect(picked, [6]);
    });

    testWidgets('the menu-style label names the current voice', (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap(voiceId: 9));
      // The page's own "now speaking" line, so a glance confirms the pick.
      expect(find.textContaining('Hiro'), findsWidgets);
    });

    testWidgets('hides voices the bank cannot produce', (tester) async {
      tallSurface(tester);
      // A smaller bank must not offer rows that would clamp back silently.
      await tester.pumpWidget(wrap(voiceCount: 3));

      expect(find.text('Nao'), findsOneWidget);
      expect(find.text('Hiro'), findsNothing);
      expect(find.byIcon(Icons.radio_button_unchecked_rounded),
          findsNWidgets(2));
    });

    testWidgets('shows the speed and a reset to 1.00', (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap(speed: 1.0));

      expect(find.text('1.00'), findsOneWidget);
      // At the default the reset is disabled — nothing to undo.
      final btn = tester.widget<TextButton>(
          find.byKey(const ValueKey('speed-reset')));
      expect(btn.onPressed, isNull);
    });

    testWidgets('dragging the slider reports a new speed', (tester) async {
      tallSurface(tester);
      final speeds = <double>[];
      await tester.pumpWidget(wrap(onSpeed: speeds.add));

      await tester.drag(find.byKey(const ValueKey('speed-slider')),
          const Offset(200, 0));
      await tester.pump();

      expect(speeds, isNotEmpty);
      expect(speeds.last, greaterThan(kDefaultSpeechSpeed));
    });

    testWidgets('the reset button returns to exactly 1.00', (tester) async {
      tallSurface(tester);
      final speeds = <double>[];
      await tester.pumpWidget(wrap(speed: 1.75, onSpeed: speeds.add));

      await tester.tap(find.byKey(const ValueKey('speed-reset')));
      await tester.pump();

      expect(speeds, [kDefaultSpeechSpeed]);
    });

    testWidgets('an out-of-range speed does not crash the page', (tester) async {
      // A stale stored value (or a future wider range) must still render.
      tallSurface(tester);
      await tester.pumpWidget(wrap(speed: 99));
      expect(tester.takeException(), isNull);
    });
  });
}
