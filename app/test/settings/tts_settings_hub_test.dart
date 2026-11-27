// The Voice row in settings opens ONE page with a Local/Online switch and the
// matching body below. Mirrors llm_settings_hub_test.dart's contract.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/edge_tts_client.dart';
import 'package:kotoba/src/features/chat/online_voice_preview.dart';
import 'package:kotoba/src/core/speech/voice_catalog.dart';
import 'package:kotoba/src/features/chat/tts_settings_page.dart';

class FakeOnlinePreviewPlayer extends OnlineVoicePreviewPlayer {
  final toggled = <({String voice, double speed})>[];

  @override
  String? playing;

  @override
  String? generating;

  @override
  bool get busy => false;

  @override
  Future<void> toggle(String voice, {double speed = 0.9}) async {
    toggled.add((voice: voice, speed: speed));
    playing = playing == voice ? null : voice;
  }

  @override
  Future<void> stop() async => playing = null;

  @override
  Future<void> dispose() async {}
}

void main() {
  final applied = <bool>[];
  final voices = <int>[];
  final speeds = <double>[];
  final personas = <String>[];

  Widget hub({bool online = false, OnlineVoicePreviewPlayer Function()? previewFactory}) =>
      MaterialApp(
        home: TtsSettingsPage(
          online: online,
          onOnlineChanged: (v) async => applied.add(v),
          voiceId: 0,
          speed: 0.9,
          onVoiceChanged: voices.add,
          onSpeedChanged: speeds.add,
          onlineVoice: kEdgePersona,
          onlineSpeed: 0.9,
          onOnlineVoiceChanged: personas.add,
          onOnlineSpeedChanged: speeds.add,
          onlinePlayerFactory: previewFactory,
        ),
      );

  /// A tall surface keeps every persona tile on screen without scrolling, so
  /// the tests exercise selection/preview rather than ListView laziness.
  Future<void> tallSurface(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  setUp(() {
    applied.clear();
    voices.clear();
    speeds.clear();
    personas.clear();
  });

  testWidgets('the Local/Online choice is on top with the matching body',
      (tester) async {
    await tallSurface(tester);
    await tester.pumpWidget(hub());
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('tts-mode-local')), findsOneWidget);
    expect(find.byKey(const ValueKey('tts-mode-online')), findsOneWidget);
    expect(find.text('How should replies be spoken?'), findsOneWidget);
    // Local body: the bank voices are listed, the Edge personas are not.
    // Shizuka is first in display order and therefore on screen.
    expect(find.text(voicesForDisplay(null).first.name), findsOneWidget);
    expect(find.text('ONLINE VOICES'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('tts-mode-online')));
    await tester.pumpAndSettle();

    expect(applied, [true]);
    expect(find.text('ONLINE VOICES'), findsOneWidget);
    expect(find.text('SPEED'), findsOneWidget);
  });

  testWidgets('online shows all four personas and their preview buttons',
      (tester) async {
    await tallSurface(tester);
    await tester.pumpWidget(hub(online: true));
    await tester.pumpAndSettle();

    for (final p in kEdgePersonaInfo) {
      await tester.ensureVisible(find.byKey(ValueKey('online-voice-${p.id}')));
      expect(find.byKey(ValueKey('online-voice-${p.id}')), findsOneWidget);
      expect(find.text(p.name), findsWidgets);
    }
    // No player supplied → no play buttons (the test host has no audio plugin).
    expect(find.byIcon(Icons.play_circle_outline_rounded), findsNothing);
  });

  testWidgets('selecting a persona changes the online voice', (tester) async {
    await tallSurface(tester);
    await tester.pumpWidget(hub(online: true));
    await tester.pumpAndSettle();

    final other = kEdgePersonaInfo.firstWhere((p) => p.id != kEdgePersona);
    await tester.ensureVisible(find.byKey(ValueKey('online-voice-${other.id}')));
    await tester.tap(find.byKey(ValueKey('online-voice-${other.id}')));
    await tester.pumpAndSettle();

    expect(personas, [other.id]);
  });

  testWidgets('preview auditions the tapped persona at the current speed',
      (tester) async {
    await tallSurface(tester);
    final player = FakeOnlinePreviewPlayer();
    await tester.pumpWidget(
      hub(online: true, previewFactory: () => player),
    );
    await tester.pumpAndSettle();

    for (final p in kEdgePersonaInfo) {
      await tester.ensureVisible(find.byKey(ValueKey('online-preview-${p.id}')));
      expect(
        find.byKey(ValueKey('online-preview-${p.id}')),
        findsOneWidget,
      );
    }
    final other = kEdgePersonaInfo.firstWhere((p) => p.id != kEdgePersona);
    await tester.ensureVisible(find.byKey(ValueKey('online-preview-${other.id}')));
    await tester.tap(find.byKey(ValueKey('online-preview-${other.id}')));
    await tester.pumpAndSettle();

    expect(player.toggled, [
      (voice: other.id, speed: 0.9),
    ]);
    expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);
  });

  testWidgets('the online speed slider works independently', (tester) async {
    await tallSurface(tester);
    await tester.pumpWidget(hub(online: true));
    await tester.pumpAndSettle();

    final slider =
        tester.widget<Slider>(find.byKey(const ValueKey('speed-slider')));
    expect(slider.min, 0.5);
    expect(slider.max, 1.0);
    await tester.drag(find.byKey(const ValueKey('speed-slider')),
        const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(speeds, isNotEmpty);
    expect(speeds.last, inInclusiveRange(0.5, 1.0));
  });
}



