import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/features/chat/local_model_settings.dart';
import 'package:kotoba/src/features/chat/provider_settings.dart';
import 'package:kotoba/src/features/chat/voice_settings_page.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets('provider form remains usable in a narrow window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: ProviderEditPage()));
    await tester.pumpAndSettle();

    expect(find.text('Models'), findsOneWidget);
    expect(find.byKey(const ValueKey('add-model-button')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('voice settings rows do not overflow on a phone-sized window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: VoiceSettingsPage(
          voiceId: 0,
          speed: 0.9,
          voiceCount: 4,
          onVoiceChanged: (_) {},
          onSpeedChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SPEAKING VOICE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('model cards stay within a phone-sized settings rail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: LocalModelSettingsPage(
          selected: LocalModelCatalog.fallback.id,
          onSelect: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Local model'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
