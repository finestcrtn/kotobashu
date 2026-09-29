// Regression: the settings page must actually show a change.
//
// The bug this pins was invisible to the page's own unit tests, and it is a
// wiring problem rather than a widget problem:
//
//   ChatPage.setState() rebuilds ChatPage, which sits BELOW the pushed route in
//   the Navigator overlay. A route's page widget is built once, when the route is
//   pushed, and is NOT rebuilt when the route underneath calls setState. So
//   `VoiceSettingsPage(voiceId: _voiceId, ...)` captured the values as they were
//   at push time and kept rendering those forever.
//
// The visible symptom was: taps animated and the callbacks fired (the voice and
// config.json really did change) but the radio never moved and the slider
// snapped back to its old position — "clicks work, nothing is selected".
//
// So the test below pushes the page the way ChatPage does — from a parent that
// only calls its own setState — and asserts the UI follows.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/voice_catalog.dart';
import 'package:kotoba/src/features/chat/voice_settings_page.dart';

/// Mimics ChatPage's wiring exactly: the page is pushed as a route and the
/// parent reacts to changes with its own setState.
class _Host extends StatefulWidget {
  _Host();
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int voiceId = 0;
  double speed = kDefaultSpeechSpeed;
  final appliedVoices = <int>[];
  final appliedSpeeds = <double>[];

  void _open() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => VoiceSettingsPage(
        voiceId: voiceId,
        speed: speed,
        onVoiceChanged: (id) {
          voiceId = id;
          appliedVoices.add(id);
          setState(() {}); // exactly what chat_page does
        },
        onSpeedChanged: (v) {
          speed = v;
          appliedSpeeds.add(v);
          setState(() {}); // exactly what chat_page does
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('host voice=$voiceId speed=$speed'),
              ElevatedButton(onPressed: _open, child: const Text('open')),
            ],
          ),
        ),
      );
}

void main() {
  setUp(() {
    // The page is long; give it room so rows are actually on screen.
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  Future<void> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(MaterialApp(home: _Host()));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('tapping a voice moves the selection ON the pushed page',
      (tester) async {
    await openPage(tester);

    expect(find.byIcon(Icons.radio_button_checked_rounded), findsOneWidget);
    // Nao is selected at the start.
    expect(find.byIcon(Icons.radio_button_unchecked_rounded),
        findsNWidgets(kVoices.length - 1));

    await tester.tap(find.byKey(const ValueKey('voice-6')));
    await tester.pump();

    // The page must follow, not snap back to the value it was built with.
    expect(
      tester
          .widgetList<Icon>(find.byType(Icon))
          .where((i) => i.icon == Icons.radio_button_checked_rounded)
          .length,
      1,
      reason: 'exactly one radio stays checked',
    );
    // And the checked one is now on Rei, not Nao: the selected tile is tinted.
    final checked = find.descendant(
      of: find.byKey(const ValueKey('voice-6')),
      matching: find.byIcon(Icons.radio_button_checked_rounded),
    );
    expect(checked, findsOneWidget,
        reason: 'the tap did not move the selection to Rei');
  });

  testWidgets('dragging the slider moves it and it STAYS moved',
      (tester) async {
    await openPage(tester);

    double? before;
    double? after;
    // Read the slider's value through the widget before and after a drag.
    before = tester
        .widget<Slider>(find.byKey(const ValueKey('speed-slider')))
        .value;
    expect(before, kDefaultSpeechSpeed);

    await tester.drag(
        find.byKey(const ValueKey('speed-slider')), const Offset(120, 0));
    await tester.pump();

    after =
        tester.widget<Slider>(find.byKey(const ValueKey('speed-slider'))).value;
    expect(after, isNot(before),
        reason: 'the slider snapped back instead of holding the new value');
  });

  testWidgets('tapping reset holds 1.00 on the pushed page', (tester) async {
    await openPage(tester);

    await tester.drag(
        find.byKey(const ValueKey('speed-slider')), const Offset(-120, 0));
    await tester.pump();
    expect(
      tester.widget<Slider>(find.byKey(const ValueKey('speed-slider'))).value,
      isNot(kDefaultSpeechSpeed),
    );

    await tester.tap(find.byKey(const ValueKey('speed-reset')));
    await tester.pump();

    expect(
      tester.widget<Slider>(find.byKey(const ValueKey('speed-slider'))).value,
      kDefaultSpeechSpeed,
    );
    // …and the readout follows it.
    expect(find.text(kDefaultSpeechSpeed.toStringAsFixed(2)), findsOneWidget);
  });

  testWidgets('the change is reported to the host so it can persist it',
      (tester) async {
    await openPage(tester);

    await tester.tap(find.byKey(const ValueKey('voice-3')));
    await tester.pump();
    // The host's own label reflects the change, proving the callback fired.
    expect(find.text('host voice=3 speed=${kDefaultSpeechSpeed}'), findsOneWidget);
  });
}
