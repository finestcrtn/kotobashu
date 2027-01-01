import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/prompts/prompt_system.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/chat/prompt_settings_page.dart';

void main() {
  late Directory tmp;
  late PromptManager manager;
  const enJa = LanguagePair(target: 'ja', native_: 'en');
  const enDe = LanguagePair(target: 'de', native_: 'en');

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('prompt_settings_test_');
    manager = PromptManager(tmp.path);
    await manager.load();
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pump(WidgetTester tester, LanguagePair pair) async {
    tester.view.physicalSize = const Size(1000, 5200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: PromptSettingsPage(manager: manager, pair: pair),
      ),
    );
    await tester.pump();
  }

  testWidgets('edit starts from current text, saves override, reset restores',
      (tester) async {
    await pump(tester, enJa);
    await tester.tap(find.byKey(const ValueKey('prompt-edit-master')));
    await tester.pumpAndSettle();

    final field = find.byKey(const ValueKey('prompt-text-field-master'));
    expect(field, findsOneWidget);
    final initial = tester.widget<TextField>(field).controller!.text;
    expect(initial, PromptRegistry.masterBase);

    await tester.enterText(field, 'CUSTOM MASTER');
    await tester.tap(find.byKey(const ValueKey('save-prompt-master')));
    await tester.pumpAndSettle();
    expect(manager.promptText(PromptId.master), 'CUSTOM MASTER');

    // Reopen: Edit starts from the custom text, not blank or default.
    await tester.tap(find.byKey(const ValueKey('prompt-edit-master')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('prompt-text-field-master')),
          )
          .controller!
          .text,
      'CUSTOM MASTER',
    );
    // Reset inside dialog restores default and prefills it.
    await tester.tap(find.byKey(const ValueKey('reset-prompt-master')));
    await tester.pumpAndSettle();
    expect(manager.promptText(PromptId.master), PromptRegistry.masterBase);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('prompt-text-field-master')),
          )
          .controller!
          .text,
      PromptRegistry.masterBase,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('row reset button restores shipped default', (tester) async {
    await manager.setPromptText(PromptId.translate, 'X');
    await pump(tester, enJa);
    expect(find.byKey(const ValueKey('prompt-reset-translate')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('prompt-reset-translate')));
    await tester.pumpAndSettle();
    expect(manager.promptText(PromptId.translate), PromptRegistry.translateBase);
    expect(find.byKey(const ValueKey('prompt-reset-translate')), findsNothing);
  });

  testWidgets('built-in injection edit and reset', (tester) async {
    await pump(tester, enJa);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('injection-edit-ja_master')),
      300,
    );
    await tester.tap(find.byKey(const ValueKey('injection-edit-ja_master')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('injection-text-ja_master'));
    expect(field, findsOneWidget);
    expect(
      tester.widget<TextField>(field).controller!.text,
      contains('kana and kanji only'),
    );
    await tester.enterText(field, 'CUSTOM JA');
    await tester.tap(find.byKey(const ValueKey('save-injection-ja_master')));
    await tester.pumpAndSettle();
    expect(manager.injectionText('ja_master'), 'CUSTOM JA');

    await tester.tap(find.byKey(const ValueKey('injection-reset-ja_master')));
    await tester.pumpAndSettle();
    expect(manager.isInjectionTextCustomized('ja_master'), isFalse);
  });

  testWidgets('language-specific injections only show for selected target',
      (tester) async {
    await pump(tester, enJa);
    expect(find.byKey(const ValueKey('injection-row-ja_master')), findsOneWidget);
    expect(find.byKey(const ValueKey('injection-row-ja_explain')), findsOneWidget);

    await pump(tester, enDe);
    expect(find.byKey(const ValueKey('injection-row-ja_master')), findsNothing);
    expect(find.byKey(const ValueKey('injection-row-ja_explain')), findsNothing);
    expect(find.byKey(const ValueKey('injection-row-firm')), findsOneWidget);
  });

  testWidgets('create target-scoped injection, attach, delete disables it',
      (tester) async {
    await pump(tester, enJa);
    await tester.ensureVisible(
      find.byKey(const ValueKey('new-injection-button')),
    );
    await tester.tap(find.byKey(const ValueKey('new-injection-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('new-injection-name')),
      'My Japanese rule',
    );
    await tester.enterText(
      find.byKey(const ValueKey('new-injection-text')),
      'CUSTOM-RULE-XYZ',
    );
    await tester.tap(find.byKey(const ValueKey('new-injection-scope-target')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('save-new-injection')));
    await tester.pumpAndSettle();

    final custom = manager.allInjections.firstWhere(
      (i) => i.name == 'My Japanese rule',
    );
    expect(custom.builtIn, isFalse);
    expect(custom.scope, InjectionScope.targetLanguage);
    expect(custom.language, 'ja');
    expect(find.byKey(ValueKey('injection-row-${custom.id}')), findsOneWidget);

    // Attach to Chat replies via Add injections.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('prompt-edit-master')),
      -300,
    );
    await tester.tap(find.byKey(const ValueKey('prompt-edit-master')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('add-injections-master')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-injections-master')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(ValueKey('add-inj-master-${custom.id}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('add-inj-master-${custom.id}')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('save-prompt-master')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-prompt-master')));
    await tester.pumpAndSettle();
    expect(
      manager.compose(PromptId.master, pair: enJa),
      contains('CUSTOM-RULE-XYZ'),
    );
    expect(
      manager.compose(PromptId.master, pair: enDe),
      isNot(contains('CUSTOM-RULE-XYZ')),
    );

    // Delete custom injection from its row: no injection happens at all.
    await tester.ensureVisible(
      find.byKey(ValueKey('injection-delete-${custom.id}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('injection-delete-${custom.id}')));
    await tester.pumpAndSettle();
    expect(manager.injectionById(custom.id), isNull);
    expect(
      manager.compose(PromptId.master, pair: enJa),
      isNot(contains('CUSTOM-RULE-XYZ')),
    );
  });

  testWidgets('prompt edit hides injections from other language pairs',
      (tester) async {
    await pump(tester, enDe);
    await tester.tap(find.byKey(const ValueKey('prompt-edit-master')));
    await tester.pumpAndSettle();
    // en-de shows FIRM but not the Japanese target rule.
    expect(find.byKey(const ValueKey('remove-master-firm')), findsOneWidget);
    expect(find.byKey(const ValueKey('remove-master-ja_master')), findsNothing);
  });

  testWidgets('injections are grouped into common, target-only and native-only',
      (tester) async {
    await pump(tester, enJa);
    expect(find.byKey(const ValueKey('injections-section-common')), findsOneWidget);
    expect(find.byKey(const ValueKey('injections-section-target')), findsOneWidget);
    expect(find.byKey(const ValueKey('injections-section-native')), findsOneWidget);
    expect(find.text('Common — all language pairs'), findsOneWidget);
    expect(find.text('Japanese only'), findsOneWidget);
    expect(find.text('English only'), findsOneWidget);

    // Common section rows are above target-only rows, which are above native.
    final commonY = tester
        .getTopLeft(find.byKey(const ValueKey('injections-section-common')))
        .dy;
    final targetY = tester
        .getTopLeft(find.byKey(const ValueKey('injections-section-target')))
        .dy;
    final nativeY = tester
        .getTopLeft(find.byKey(const ValueKey('injections-section-native')))
        .dy;
    expect(commonY, lessThan(targetY));
    expect(targetY, lessThan(nativeY));

    // No Japanese-only row leaks into a pair whose target isn't Japanese.
    await pump(tester, const LanguagePair(target: 'uk', native_: 'en'));
    expect(find.byKey(const ValueKey('injections-section-target')), findsNothing);
    expect(find.byKey(const ValueKey('injections-section-native')), findsOneWidget);
    expect(find.text('English only'), findsOneWidget);
    expect(find.byKey(const ValueKey('injection-row-ja_master')), findsNothing);

    // French native + Russian target: target rules are Russian only and
    // native section title is French only.
    await pump(tester, const LanguagePair(target: 'ru', native_: 'fr'));
    expect(find.byKey(const ValueKey('injections-section-target')), findsOneWidget);
    expect(find.text('Russian only'), findsOneWidget);
    expect(find.text('French only'), findsOneWidget);
    expect(find.byKey(const ValueKey('injection-row-ru_cd_word_rules')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('injection-row-ja_master')), findsNothing);
    expect(find.byKey(const ValueKey('injection-row-explain_native_fr')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('injection-row-explain_native_en')),
        findsNothing);
  });

  testWidgets('prompt cards have visible gaps between them', (tester) async {
    await pump(tester, enJa);
    final master = find.byKey(const ValueKey('prompt-row-master'));
    final translate = find.byKey(const ValueKey('prompt-row-translate'));
    expect(master, findsOneWidget);
    expect(translate, findsOneWidget);
    final gap = tester.getTopLeft(translate).dy -
        tester.getBottomLeft(master).dy;
    expect(gap, greaterThanOrEqualTo(8));
  });
}
