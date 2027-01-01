import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/prompts/prompt_system.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  late Directory tmp;
  late PromptManager m;
  const enJa = LanguagePair(target: 'ja', native_: 'en');
  const ruEn = LanguagePair(target: 'en', native_: 'ru');
  const enDe = LanguagePair(target: 'de', native_: 'en');
  const jaEn = LanguagePair(target: 'en', native_: 'ja');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('prompts_test_');
    m = PromptManager(tmp.path);
    await m.load();
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  group('default composition', () {
    test('master gets universal base + common + Japanese target injection', () {
      final en = m.compose(PromptId.master, pair: enJa);
      expect(en, startsWith('You are a language partner in Japanese.'));
      expect(en, contains('maximum 1-3 short spoken sentences'));
      expect(en, contains('kana and kanji only'));
      expect(en, isNot(contains('{target}')));
      expect(en, isNot(contains('{native}')));

      final ru = m.compose(PromptId.master, pair: ruEn);
      expect(ru, startsWith('You are a language partner in English.'));
      expect(ru, contains('even if the learner writes in Russian'));
      expect(ru, isNot(contains('kana and kanji')));
    });

    test('translate uses source/output keys, no Japanese rule', () {
      final en = m.compose(PromptId.translate, pair: enJa);
      expect(en, contains('Translate the Japanese parts'));
      expect(en, contains('Source language: Japanese. Output language: English.'));
      expect(en, isNot(contains('kana and kanji')));
      final ru = m.compose(PromptId.translate, pair: ruEn);
      expect(ru, contains('Source language: English. Output language: Russian.'));
    });

    test('Japanese native (ja-en) does not get Japanese target rules', () {
      final all = m.injectionsForPair(jaEn).map((i) => i.id).toList();
      expect(all, isNot(contains('ja_master')));
      expect(all, isNot(contains('ja_explain')));
      expect(all, isNot(contains('ja_correct')));
      final explain = m.compose(PromptId.explain, pair: jaEn);
      expect(explain, isNot(contains('For Japanese:')));
    });

    test('level and personality dynamic injections only for master', () {
      final master = m.compose(
        PromptId.master,
        pair: enJa,
        levelText: 'LEVEL X',
        personalityText: 'PERSONA Y',
      );
      expect(master, contains('LEVEL X'));
      expect(master, contains('PERSONA Y'));
      final explain = m.compose(
        PromptId.explain,
        pair: enJa,
        levelText: 'LEVEL X',
        personalityText: 'PERSONA Y',
      );
      expect(explain, isNot(contains('LEVEL X')));
      expect(explain, isNot(contains('PERSONA Y')));
    });
  });

  group('editing and resetting', () {
    test('edit prompt text takes effect and reset restores default', () async {
      await m.setPromptText(PromptId.translate, 'CUSTOM {target} -> {native}');
      expect(m.promptText(PromptId.translate), 'CUSTOM {target} -> {native}');
      expect(m.isPromptTextCustomized(PromptId.translate), isTrue);
      expect(
        m.compose(PromptId.translate, pair: enJa),
        contains('CUSTOM Japanese -> English'),
      );

      await m.resetPrompt(PromptId.translate);
      expect(m.isPromptTextCustomized(PromptId.translate), isFalse);
      expect(
        m.promptText(PromptId.translate),
        PromptRegistry.translateBase,
      );
      expect(
        m.compose(PromptId.translate, pair: enJa),
        contains('Source language: Japanese. Output language: English.'),
      );
    });

    test('edit built-in injection, reset restores default', () async {
      await m.setInjectionText('ja_master', 'CUSTOM JA');
      expect(m.injectionText('ja_master'), 'CUSTOM JA');
      expect(m.isInjectionTextCustomized('ja_master'), isTrue);
      expect(m.compose(PromptId.master, pair: enJa), contains('CUSTOM JA'));

      await m.resetInjection('ja_master');
      expect(m.isInjectionTextCustomized('ja_master'), isFalse);
      expect(m.injectionText('ja_master'), contains('kana and kanji only'));
    });

    test('reset prompt also restores its injection attachment list', () async {
      await m.removeInjectionFromPrompt(PromptId.master, 'firm');
      expect(
        m.promptInjectionIds(PromptId.master),
        isNot(contains('firm')),
      );
      await m.resetPrompt(PromptId.master);
      expect(m.promptInjectionIds(PromptId.master), contains('firm'));
    });

    test('overrides persist across load', () async {
      final custom = await m.createCustomInjection(
        name: 'Be funny',
        text: 'Make a small joke.',
        scope: InjectionScope.common,
      );
      await m.setPromptText(PromptId.master, 'CUSTOM MASTER');
      await m.addInjectionToPrompt(PromptId.master, custom.id);
      await m.setInjectionText('ja_explain', 'CUSTOM JA EXPLAIN');

      final reloaded = PromptManager(tmp.path);
      await reloaded.load();
      expect(reloaded.promptText(PromptId.master), 'CUSTOM MASTER');
      expect(reloaded.injectionText('ja_explain'), 'CUSTOM JA EXPLAIN');
      expect(
        reloaded.promptInjectionIds(PromptId.master),
        contains(custom.id),
      );
      expect(reloaded.injectionById(custom.id)?.name, 'Be funny');
    });

    test('corrupt overrides file falls back to defaults', () async {
      await File('${tmp.path}/prompt_overrides.json').writeAsString('{oops');
      final broken = PromptManager(tmp.path);
      await broken.load();
      expect(broken.promptText(PromptId.master), PromptRegistry.masterBase);
      expect(broken.allInjections.length, PromptRegistry.injections.length);
    });
  });

  group('custom injections and scopes', () {
    test('target/native scopes only apply on matching pair side', () async {
      final t = await m.createCustomInjection(
        name: 'Target rule',
        text: 'TARGET-RULE-ONLY',
        scope: InjectionScope.targetLanguage,
        language: 'ja',
      );
      final n = await m.createCustomInjection(
        name: 'Native rule',
        text: 'NATIVE-RULE-ONLY',
        scope: InjectionScope.nativeLanguage,
        language: 'ja',
      );
      expect(t.scope, InjectionScope.targetLanguage);
      expect(n.language, 'ja');

      // en-ja: ja is target, so target rule applies, native rule does not.
      final p1 = m.injectionsForPair(enJa).map((i) => i.id).toSet();
      expect(p1, contains(t.id));
      expect(p1, isNot(contains(n.id)));

      // ja-en: ja is native, so native rule applies, target rule does not.
      final p2 = m.injectionsForPair(jaEn).map((i) => i.id).toSet();
      expect(p2, contains(n.id));
      expect(p2, isNot(contains(t.id)));

      // en-de: neither applies.
      final p3 = m.injectionsForPair(enDe).map((i) => i.id).toSet();
      expect(p3, isNot(contains(t.id)));
      expect(p3, isNot(contains(n.id)));
    });

    test('attach custom injection, delete it → no injection happens', () async {
      final c = await m.createCustomInjection(
        name: 'Extra',
        text: 'EXTRA-INJECTION-TEXT',
        scope: InjectionScope.common,
      );
      await m.addInjectionToPrompt(PromptId.master, c.id);
      expect(m.compose(PromptId.master, pair: enJa), contains('EXTRA-INJECTION-TEXT'));

      await m.deleteCustomInjection(c.id);
      expect(m.injectionById(c.id), isNull);
      final after = m.compose(PromptId.master, pair: enJa);
      expect(after, isNot(contains('EXTRA-INJECTION-TEXT')));
      // Even if a stale id remains in a stored attachment list, it is skipped.
      await m.setPromptInjectionIds(PromptId.master, [...m.promptInjectionIds(PromptId.master), c.id]);
      expect(m.compose(PromptId.master, pair: enJa), isNot(contains('EXTRA-INJECTION-TEXT')));
    });

    test('built-in reset does not delete built-in; custom reset is no-op', () async {
      await m.resetInjection('firm');
      expect(m.injectionById('firm'), isNotNull);
      final c = await m.createCustomInjection(
        name: 'Mine',
        text: 'mine',
        scope: InjectionScope.common,
      );
      await m.updateCustomInjection(
        id: c.id,
        name: 'Mine 2',
        text: 'mine 2',
        scope: InjectionScope.common,
      );
      await m.resetInjection(c.id);
      expect(m.injectionById(c.id)?.text, 'mine 2');
    });

    test('custom scope update changes visibility', () async {
      final c = await m.createCustomInjection(
        name: 'Scope switch',
        text: 'S-FLEX',
        scope: InjectionScope.common,
      );
      await m.addInjectionToPrompt(PromptId.master, c.id);
      expect(m.compose(PromptId.master, pair: enDe), contains('S-FLEX'));
      await m.updateCustomInjection(
        id: c.id,
        name: 'Scope switch',
        text: 'S-FLEX',
        scope: InjectionScope.targetLanguage,
        language: 'ja',
      );
      expect(m.compose(PromptId.master, pair: enJa), contains('S-FLEX'));
      expect(m.compose(PromptId.master, pair: enDe), isNot(contains('S-FLEX')));
    });

    test('attachable list only shows common + active target/native scopes', () async {
      final custom = await m.createCustomInjection(
        name: 'JA-target',
        text: 'x',
        scope: InjectionScope.targetLanguage,
        language: 'ja',
      );
      final enJaIds = m.attachableInjections(enJa).map((i) => i.id).toSet();
      expect(enJaIds, contains('firm'));
      expect(enJaIds, contains('ja_master'));
      expect(enJaIds, contains(custom.id));
      final enDeIds = m.attachableInjections(enDe).map((i) => i.id).toSet();
      expect(enDeIds, contains('firm'));
      expect(enDeIds, isNot(contains('ja_master')));
      expect(enDeIds, isNot(contains(custom.id)));
    });

    test('removing a hidden language injection on another pair is preserved', () async {
      // Master has ja_master attached; editing on en-de should not show it, and
      // adding a common custom injection must keep ja_master in the stored list.
      final enDeIds = m
          .promptInjectionIds(PromptId.master)
          .where((id) => m.injectionById(id)?.appliesTo(enDe) ?? false)
          .toList();
      expect(enDeIds, isNot(contains('ja_master')));
      final c = await m.createCustomInjection(
        name: 'Common',
        text: 'COMMON',
        scope: InjectionScope.common,
      );
      await m.addInjectionToPrompt(PromptId.master, c.id);
      expect(m.promptInjectionIds(PromptId.master), contains('ja_master'));
      expect(m.compose(PromptId.master, pair: enJa), contains('kana and kanji only'));
    });

    test('override file shape is readable JSON', () async {
      final c = await m.createCustomInjection(
        name: 'X',
        text: 'Y',
        scope: InjectionScope.nativeLanguage,
        language: 'en',
      );
      final raw = jsonDecode(
        await File('${tmp.path}/prompt_overrides.json').readAsString(),
      ) as Map<String, dynamic>;
      expect(raw['version'], kPromptOverridesVersion);
      final customs = raw['custom'] as List;
      expect(customs.any((e) => (e as Map)['id'] == c.id), isTrue);
    });
  });

  group('resetAll', () {
    test('restores every prompt, injection, attachment and deletes customs',
        () async {
      final c = await m.createCustomInjection(
        name: 'Mine',
        text: 'CUSTOM',
        scope: InjectionScope.common,
      );
      await m.setPromptText(PromptId.master, 'EDITED MASTER');
      await m.setInjectionText('ja_master', 'EDITED JA');
      await m.removeInjectionFromPrompt(PromptId.master, 'firm');
      await m.addInjectionToPrompt(PromptId.master, c.id);
      await m.setPromptText(PromptId.translate, 'EDITED TRANSLATE');

      await m.resetAll();

      expect(m.promptText(PromptId.master), PromptRegistry.masterBase);
      expect(m.promptText(PromptId.translate), PromptRegistry.translateBase);
      expect(m.injectionText('ja_master'), contains('kana and kanji only'));
      expect(m.promptInjectionIds(PromptId.master),
          PromptRegistry.prompts[PromptId.master]!.defaultInjections);
      expect(m.injectionById(c.id), isNull);
      expect(m.allInjections.length, PromptRegistry.injections.length);
      expect(File('${tmp.path}/prompt_overrides.json').existsSync(), isFalse);

      // A reload after reset also sees defaults.
      final fresh = PromptManager(tmp.path);
      await fresh.load();
      expect(fresh.promptText(PromptId.master), PromptRegistry.masterBase);
      expect(fresh.injectionById(c.id), isNull);
    });
  });

  test('Reset everything delegates to PromptManager.resetAll', () {
    final src = File('lib/src/features/chat/chat_page.dart').readAsStringSync();
    expect(src, contains('await _prompts?.resetAll();'));
  });
}
