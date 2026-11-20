// The three old AI settings destinations are now one hub. These tests pin the
// contract: the Local/Online choice sits on top, the matching settings are
// embedded below, and every old entry point lands on this same page.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/llm_provider.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/llm/provider_store.dart';
import 'package:kotoba/src/features/chat/llm_settings_page.dart';

void main() {
  late Directory tmp;
  late ProviderStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('llm_hub_test');
    store = ProviderStore('${tmp.path}/config.json');
    await store.load();
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Widget hub(List<String> modes, {String? section}) => MaterialApp(
        home: LlmSettingsPage(
          mode: 'local',
          initialSection: section,
          providerStore: store,
          selectedModel: LocalModelCatalog.fallback.id,
          onSelectModel: (_) async {},
          onModeChanged: (m) async => modes.add(m),
          onProvidersChanged: () async {},
        ),
      );

  testWidgets('API pairs get a word-lookup source choice', (tester) async {
    final chosen = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: LlmSettingsPage(
        mode: 'local',
        providerStore: store,
        selectedModel: LocalModelCatalog.fallback.id,
        onSelectModel: (_) async {},
        onModeChanged: (_) async {},
        onProvidersChanged: () async {},
        pairUsesApi: true,
        wordLookupSource: 'google',
        onWordLookupSourceChanged: (source) async => chosen.add(source),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('lookup-source-google')), findsOneWidget);
    expect(find.byKey(const ValueKey('lookup-source-llm')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('lookup-source-llm')));
    await tester.pumpAndSettle();
    expect(chosen, ['llm']);
  });

  testWidgets('the Local/Online choice is on top and the matching settings below',
      (tester) async {
    await tester.pumpWidget(hub([]));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('llm-mode-local')), findsOneWidget);
    expect(find.byKey(const ValueKey('llm-mode-online')), findsOneWidget);
    // Default section follows the real provider mode (local here): the model
    // list is embedded, not the provider list.
    expect(
      find.text(LocalModelCatalog.all.first.displayName),
      findsWidgets,
    );
    expect(find.text('No providers configured.'), findsNothing);
  });

  testWidgets('Online with no provider shows setup instead of switching',
      (tester) async {
    final modes = <String>[];
    await tester.pumpWidget(hub(modes));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('llm-mode-online')));
    await tester.pumpAndSettle();

    expect(modes, isEmpty);
    expect(find.text('No providers configured.'), findsOneWidget);
    expect(find.byKey(const ValueKey('add-provider-button')), findsOneWidget);
  });

  group('with a configured provider', () {
    // Store IO must happen in setUp, outside the fake-async zone the widget
    // tests run in; awaiting real file IO inside the test body can hang.
    setUp(() async {
      await store.add(LlmProvider(
        id: 'prov_test',
        name: 'Test Cloud',
        baseUrl: 'https://example.invalid/v1',
        apiKey: 'not-a-real-key',
        models: const ['test-model'],
        activeModel: 'test-model',
        isActive: true,
      ));
    });

    testWidgets('it can be switched to from the top card', (tester) async {
      final modes = <String>[];
      await tester.pumpWidget(hub(modes));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('llm-mode-online')));
      await tester.pumpAndSettle();

      expect(modes, ['online']);
    });
  });

  testWidgets('a preselected section is honoured by empty-state links',
      (tester) async {
    await tester.pumpWidget(hub([], section: 'online'));
    await tester.pumpAndSettle();

    expect(find.text('No providers configured.'), findsOneWidget);
    expect(find.byKey(const ValueKey('add-provider-button')), findsOneWidget);
  });

  testWidgets('the hub can still open the dedicated full pages', (tester) async {
    await tester.pumpWidget(hub([]));
    await tester.pumpAndSettle();

    // Local section → the original local-model page.
    await tester.tap(find.byKey(const ValueKey('open-dedicated-settings')));
    await tester.pumpAndSettle();
    expect(find.text('Local model'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Online section → the original provider page.
    await tester.tap(find.byKey(const ValueKey('llm-mode-online')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('open-dedicated-settings')));
    await tester.pumpAndSettle();
    expect(find.text('LLM Providers'), findsOneWidget);
  });
}
