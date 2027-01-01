// Placement changes that are easy to undo by accident: the personality Create
// action, the appearance brightness switch, and the order of the AI settings
// sections. Plus the new monochrome theme's palette contract.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/personality/personality_store.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';
import 'package:kotoba/src/features/chat/personality_settings_page.dart';

void main() {
  late PersonalityStore personaStore;
  late Directory personaDir;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  // Real dart:io work has to happen outside the fake-async widget test body.
  setUpAll(() async {
    personaDir = Directory(
      '${Directory.systemTemp.path}/kotoba-personality-ui-${DateTime.now().microsecondsSinceEpoch}',
    );
    await personaDir.create(recursive: true);
    personaStore = PersonalityStore(personaDir.path);
    await personaStore.load();
    await personaStore.create(name: 'Tester', prompt: 'Be helpful.');
  });

  tearDownAll(() {
    if (personaDir.existsSync()) personaDir.deleteSync(recursive: true);
  });

  test('the mono theme is black, white and grey with four distinct tools', () {
    final mono = kThemePresets.firstWhere((p) => p.id == 'mono');
    expect(mono.label, 'Mono');
    for (final p in [mono.light, mono.dark]) {
      for (final c in [
        p.canvas,
        p.surface,
        p.surfaceSoft,
        p.surfaceRaised,
        p.ink,
        p.inkSecondary,
        p.inkMuted,
        p.line,
        p.primary,
        p.secondary,
        p.tertiary,
        p.hint,
        p.translate,
        p.suggest,
        p.replay,
      ]) {
        // Every neutral has equal channels: no hue leaked in.
        expect(c.red, c.green, reason: 'not a grey: $c');
        expect(c.green, c.blue, reason: 'not a grey: $c');
      }
      expect(
        {p.hint, p.translate, p.suggest, p.replay}.length,
        4,
        reason: 'the four tool accents must stay distinguishable',
      );
    }
    expect(mono.light.canvas.red, greaterThan(200));
    expect(mono.dark.canvas.red, lessThan(40));
    expect(mono.light.primary.red, lessThan(60));
    expect(mono.dark.primary.red, greaterThan(200));
  });

  test('personality creation is a labelled bottom action', () {
    final source = File('lib/src/features/chat/personality_settings_page.dart')
        .readAsStringSync();
    expect(source, contains("const Text('Add new persona')"));
    expect(source, contains("ValueKey('add-persona-button')"));
    expect(source, contains('FilledButton.tonalIcon'));
    expect(source, contains('WideAction('));
    // The unlabelled app-bar plus is gone.
    expect(source, contains("AppBar(title: const Text('Personalities'))"));
    // Edit and delete no longer touch.
    expect(source, contains('const SizedBox(width: 8),'));
  });

  testWidgets('personality actions are visible and separated', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: PersonalitySettingsPage(store: personaStore)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final add = find.byKey(const ValueKey('add-persona-button'));
    expect(find.text('Add new persona'), findsOneWidget);
    expect(add, findsOneWidget);
    // Below the list, not in the app bar.
    expect(
      tester.getTopLeft(add).dy,
      greaterThan(tester.getBottomLeft(find.byType(ListView)).dy - 1),
    );

    final edit = find.byIcon(Icons.edit);
    final delete = find.byIcon(Icons.delete);
    expect(edit, findsOneWidget);
    expect(delete, findsOneWidget);
    expect(
      (tester.getCenter(delete).dx - tester.getCenter(edit).dx).abs(),
      greaterThan(40),
      reason: 'edit and delete must not touch',
    );
  });

  test('brightness comes before the color themes', () {
    final source = File('lib/src/features/chat/appearance_settings_page.dart')
        .readAsStringSync();
    expect(
      source.indexOf("'Brightness'"),
      lessThan(source.indexOf("'Color theme'")),
    );
    expect(
      source.indexOf('SegmentedButton<ThemeMode>'),
      lessThan(source.indexOf('for (final preset in kThemePresets)')),
    );
  });

  test('word lookup comes before the LLM generation section', () {
    final source = File('lib/src/features/chat/llm_settings_page.dart')
        .readAsStringSync();
    expect(
      source.indexOf("'Word lookup'"),
      lessThan(source.indexOf("'How should replies be generated?'")),
    );
  });

  testWidgets('default personality opens a dialog with the full prompt',
      (tester) async {
    personaStore.activeId = kDefaultPersonalityId;
    await tester.pumpWidget(
      MaterialApp(home: PersonalitySettingsPage(store: personaStore)),
    );
    await tester.pump();
    await tester.tap(find.textContaining('Default (default)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('personality-view-dialog')), findsOneWidget);
    final text = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.data ?? '')
        .join();
    expect(text, contains('CURIOUS'));
    expect(text, contains('A LITTLE WEIRD'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('personality-view-dialog')), findsNothing);
  });

  testWidgets('personality language scope is labelled "When learning:"',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PersonalitySettingsPage(
          store: personaStore,
          availablePairs: LanguagePair.pickerOrder(learning: true),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('add-persona-button')));
    await tester.pumpAndSettle();
    expect(find.text('When learning:'), findsNothing);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('When learning:'), findsOneWidget);
    expect(find.text('Japanese'), findsWidgets);
  });

  test('personality scope applies to the learning (target) language only', () {
    final scoped = Personality(
      id: 'p1',
      name: 'JP learner',
      prompt: 'x',
      scope: const ['ja'],
    );
    expect(scoped.appliesTo('en-ja'), isTrue, reason: 'ja is target');
    expect(scoped.appliesTo('ja-en'), isFalse, reason: 'ja is native, not target');
    expect(scoped.appliesTo('fr-ru'), isFalse);
  });
}
