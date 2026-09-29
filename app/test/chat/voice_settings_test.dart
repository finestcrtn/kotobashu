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
import 'package:kotoba/src/features/chat/voice_preview.dart';
import 'package:kotoba/src/features/chat/voice_settings_page.dart';

/// Stands in for the real player so tests never touch the audio plugin.
class FakePreviewPlayer extends VoicePreviewPlayer {
  final toggled = <int>[];

  @override
  int? playing;

  @override
  Future<void> toggle(int voiceId) async {
    toggled.add(voiceId);
    playing = toggled.length.isOdd ? voiceId : null;
  }

  @override
  Future<void> stop() async => playing = null;

  @override
  Future<void> dispose() async {}
}

void main() {
  group('the catalog', () {
    test('has exactly ten voices, ids 0..9 in order', () {
      expect(kVoices.length, 10);
      expect(kVoices.map((v) => v.id).toList(),
          List<int>.generate(10, (i) => i));
    });

    test('the DISPLAY order is a pure permutation: no id changes', () {
      // kVoices is bank order and its index IS the sid, so it must not be
      // reordered. Presentation order lives in kVoiceDisplayOrder only.
      expect(kVoiceDisplayOrder.toSet().toList()..sort(),
          List<int>.generate(10, (i) => i),
          reason: 'every voice must appear exactly once');
      expect(kVoiceDisplayOrder.length, kVoices.length);
      // The requested front of the list.
      expect(voicesForDisplay(null).take(3).map((v) => v.name),
          ['Shizuka', 'Yuzu', 'Hiro']);
    });

    test('display order does not renumber anything', () {
      // A saved voiceId must keep selecting the same character regardless of
      // where the row sits in the list.
      for (final v in kVoices) {
        final shown = voicesForDisplay(null).firstWhere((s) => s.name == v.name);
        expect(shown.id, v.id, reason: '${v.name} changed id in the picker');
      }
    });

    test('the rest keeps bank order after the three favourites', () {
      expect(voicesForDisplay(null).map((v) => v.name), [
        'Shizuka', 'Yuzu', 'Hiro', // asked to come first
        'Nao', 'Momo', 'Hina', 'Tora', 'Rei', 'Haru', 'Hikaru', // bank order
      ]);
    });

    test('display order still respects a bank with fewer voices', () {
      // `count` is how many voices the BANK has, so the filter is on the id —
      // a 3-voice bank holds ids 0,1,2 and the display order then applies
      // within what survives.
      expect(voicesForDisplay(3).map((v) => v.name),
          ['Shizuka', 'Nao', 'Momo']);
      expect(voicesForDisplay(5).map((v) => v.name),
          ['Shizuka', 'Yuzu', 'Nao', 'Momo', 'Hina']);
      expect(voicesForDisplay(10).map((v) => v.name).length, 10);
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
      expect(clampSpeechSpeed(0.75), 0.75);
    });

    test('a speed from the OLD wide range is pulled down to the cap', () {
      // The range was 0.6-2.0; config.json can still hold one of those, and 2.0
      // is exactly the "super fast" the range was narrowed to avoid.
      expect(clampSpeechSpeed(1.4), kMaxSpeechSpeed);
      expect(clampSpeechSpeed(2.0), kMaxSpeechSpeed);
      expect(clampSpeechSpeed(0.1), kMinSpeechSpeed);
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

    test('1.0 is the ceiling: the model is already too fast there', () {
      // Measured by ear, so it is pinned: 1.0 is the top of the slider and the
      // default sits just under it.
      expect(kMaxSpeechSpeed, 1.0);
      expect(kDefaultSpeechSpeed, 0.9);
      expect(kMinSpeechSpeed, 0.5);
    });
  });

  group('VoiceSettingsPage', () {
    Widget wrap({
      int voiceId = 0,
      double speed = 1.0,
      int? voiceCount,
      void Function(int)? onVoice,
      void Function(double)? onSpeed,
      VoicePreviewPlayer Function()? playerFactory,
      bool tagsEnabled = true,
      void Function(bool)? onTags,
    }) =>
        MaterialApp(
          home: VoiceSettingsPage(
            voiceId: voiceId,
            speed: speed,
            voiceCount: voiceCount,
            onVoiceChanged: onVoice ?? (_) {},
            onSpeedChanged: onSpeed ?? (_) {},
            tagsEnabled: tagsEnabled,
            onTagsEnabledChanged: onTags ?? (_) {},
            playerFactory: playerFactory,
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

    group('the extra-sounds switch', () {
      testWidgets('is on by default and says so', (tester) async {
        tallSurface(tester);
        await tester.pumpWidget(wrap());

        final sw = tester.widget<SwitchListTile>(
          find.byKey(const ValueKey('expression-tags-switch')),
        );
        expect(sw.value, isTrue);
        expect(find.text('Breath, laugh and cough'), findsOneWidget);
        expect(find.textContaining('occasionally end'), findsOneWidget);
      });

      testWidgets('reflects a host that starts it off', (tester) async {
        tallSurface(tester);
        await tester.pumpWidget(wrap(tagsEnabled: false));

        final sw = tester.widget<SwitchListTile>(
          find.byKey(const ValueKey('expression-tags-switch')),
        );
        expect(sw.value, isFalse);
        expect(find.textContaining('no added sounds'), findsOneWidget);
      });

      testWidgets('tapping it reports the new value to the host',
          (tester) async {
        tallSurface(tester);
        final seen = <bool>[];
        await tester.pumpWidget(wrap(onTags: seen.add));

        final key = find.byKey(const ValueKey('expression-tags-switch'));
        await tester.tap(key);
        await tester.pumpAndSettle();
        expect(seen, [false]);

        // And the row must SHOW the new state. This page was shipped broken once
        // precisely because a pushed route does not rebuild from the parent's
        // setState, so the page owns its state and the assertion is on the
        // rendered tile, not just on the callback having fired.
        expect(
          tester.widget<SwitchListTile>(key).value,
          isFalse,
          reason: 'the tile must reflect the change even if the host ignores it',
        );
        expect(find.textContaining('no added sounds'), findsOneWidget);
      });

      testWidgets('tapping it twice returns to on', (tester) async {
        tallSurface(tester);
        final seen = <bool>[];
        await tester.pumpWidget(wrap(onTags: seen.add));

        final key = find.byKey(const ValueKey('expression-tags-switch'));
        await tester.tap(key);
        await tester.pumpAndSettle();
        await tester.tap(key);
        await tester.pumpAndSettle();
        expect(seen, [false, true]);
      });

      testWidgets('is disabled when the host does not offer the setting',
          (tester) async {
        tallSurface(tester);
        await tester.pumpWidget(MaterialApp(
          home: VoiceSettingsPage(
            voiceId: 0,
            speed: 0.9,
            onVoiceChanged: (_) {},
            onSpeedChanged: (_) {},
          ),
        ));
        final sw = tester.widget<SwitchListTile>(
          find.byKey(const ValueKey('expression-tags-switch')),
        );
        expect(sw.onChanged, isNull, reason: 'no callback, so it must not move');
      });
    });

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
      // Default surface: the last row is off-screen and not yet built. Its
      // position comes from the DISPLAY order, not the bank order.
      final lastOnScreen = voicesForDisplay(null).last;
      await tester.pumpWidget(wrap());
      expect(find.text(lastOnScreen.name), findsNothing);

      await tester.scrollUntilVisible(find.text(lastOnScreen.name), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text(lastOnScreen.name), findsOneWidget);
    });

    testWidgets('rows appear in the display order, not the bank order',
        (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap());

      // Vertical positions must follow the requested order.
      double yOf(int id) =>
          tester.getTopLeft(find.byKey(ValueKey('voice-$id'))).dy;
      expect(yOf(2), lessThan(yOf(4))); // Shizuka above Yuzu
      expect(yOf(4), lessThan(yOf(9))); // Yuzu above Hiro
      expect(yOf(9), lessThan(yOf(0))); // Hiro above Nao, then bank order
      expect(yOf(0), lessThan(yOf(1)));
      expect(yOf(8), greaterThan(yOf(7))); // Hikaru last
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

    testWidgets('shows the speed and a reset to the default', (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap(speed: kDefaultSpeechSpeed));

      expect(find.text(kDefaultSpeechSpeed.toStringAsFixed(2)),
          findsOneWidget);
      // At the default the reset is disabled — nothing to undo.
      final btn = tester.widget<TextButton>(
          find.byKey(const ValueKey('speed-reset')));
      expect(btn.onPressed, isNull);
    });

    testWidgets('the slider sits ABOVE the voice list', (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap());

      // Position, not just presence: speed is the control to reach first.
      final slider =
          tester.getTopLeft(find.byKey(const ValueKey('speed-slider')));
      final firstVoice =
          tester.getTopLeft(find.byKey(const ValueKey('voice-0')));
      expect(slider.dy, lessThan(firstVoice.dy));
      expect(find.text('SPEED'), findsOneWidget);
    });

    testWidgets('the slider spans 0.5 to 1.0 only', (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap());

      final slider =
          tester.widget<Slider>(find.byKey(const ValueKey('speed-slider')));
      expect(slider.min, 0.5);
      expect(slider.max, 1.0);
      // A tenth per stop: 0.5, 0.6 ... 1.0.
      expect(slider.divisions, 10);
    });

    testWidgets('dragging the slider reports a new speed', (tester) async {
      tallSurface(tester);
      final speeds = <double>[];
      await tester.pumpWidget(wrap(onSpeed: speeds.add));
      final before =
          tester.widget<Slider>(find.byKey(const ValueKey('speed-slider'))).value;

      await tester.drag(find.byKey(const ValueKey('speed-slider')),
          const Offset(60, 0));
      await tester.pump();

      expect(speeds, isNotEmpty, reason: 'the drag reported nothing');
      // Whatever the gesture resolved to, it must be a legal value and the
      // slider must HOLD it rather than reverting.
      final after =
          tester.widget<Slider>(find.byKey(const ValueKey('speed-slider'))).value;
      expect(after, isNot(before));
      expect(after, inInclusiveRange(kMinSpeechSpeed, kMaxSpeechSpeed));
      expect(after, speeds.last);
    });

    testWidgets('the reset button returns to the default', (tester) async {
      tallSurface(tester);
      final speeds = <double>[];
      // A value from the OLD range: must clamp, not crash or reset silently.
      await tester.pumpWidget(wrap(speed: 1.75, onSpeed: speeds.add));

      await tester.tap(find.byKey(const ValueKey('speed-reset')));
      await tester.pump();

      expect(speeds, [kDefaultSpeechSpeed]);
    });

    testWidgets('play buttons are hidden without a player', (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap());
      // No playerFactory -> no audio plugin needed, and no dead controls.
      expect(find.byIcon(Icons.play_circle_outline_rounded), findsNothing);
    });

    testWidgets('every voice gets a play button when a player is supplied',
        (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(wrap(playerFactory: FakePreviewPlayer.new));
      for (final v in kVoices) {
        expect(find.byKey(ValueKey('preview-${v.id}')), findsOneWidget,
            reason: '${v.name} has no preview button');
      }
      expect(find.byIcon(Icons.play_circle_outline_rounded),
          findsNWidgets(kVoices.length));
    });

    testWidgets('tapping a play button auditions that voice, not another',
        (tester) async {
      tallSurface(tester);
      final player = FakePreviewPlayer();
      await tester.pumpWidget(wrap(playerFactory: () => player));

      await tester.tap(find.byKey(const ValueKey('preview-5')));
      await tester.pump();
      expect(player.toggled, [5]);

      // The row it played is now a stop button, the others still play.
      expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);
      expect(find.byIcon(Icons.play_circle_outline_rounded),
          findsNWidgets(kVoices.length - 1));
    });

    testWidgets('auditioning does NOT change the selected voice',
        (tester) async {
      tallSurface(tester);
      await tester.pumpWidget(
          wrap(voiceId: 0, playerFactory: FakePreviewPlayer.new));

      await tester.tap(find.byKey(const ValueKey('preview-7')));
      await tester.pump();

      // Picking a voice by ear means hearing the ones you did not pick.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('voice-0')),
          matching: find.byIcon(Icons.radio_button_checked_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('voice-7')),
          matching: find.byIcon(Icons.radio_button_unchecked_rounded),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an out-of-range speed does not crash the page', (tester) async {
      // A stale stored value (or a future wider range) must still render.
      tallSurface(tester);
      await tester.pumpWidget(wrap(speed: 99));
      expect(tester.takeException(), isNull);
    });
  });
}
