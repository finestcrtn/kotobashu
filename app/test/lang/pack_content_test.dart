// The gate for the five files added after stages 1-7.
//
// Stages 1-7 routed the four prompts through files and left the roleplay
// machinery as Dart constants. That is the exact bug this whole phase exists to
// prevent, and it hid in the one place it hides best: a pack whose master prompt
// says "reply in Russian" while its approval classifier still asks whether the
// user wants the Japanese cafe barista.
//
// So two things are pinned here:
//
//   1. The seed is BYTE-IDENTICAL to the consts the app used before. These texts
//      were QC'd against a model's real failures; "I moved it" and "I reworded
//      it" are indistinguishable in a diff of the plumbing and are not the same
//      thing to the user.
//   2. No runtime path reaches for one of these consts directly. The Stage 5 gate
//      checked four prompt names; this one checks the roleplay and tool-prompt
//      names, and it checks them the way that CATCHES things -- by looking for
//      the identifier, not for a filename in quotes.
//
// That second point is a correction. The Stage 5 gate searched for
// `'master.md'` and missed `'$_referencesDir/master.md'`, an interpolated path,
// and a live per-turn read was silently failing for a whole phase.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_initiators.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/brain/roleplay/tool_prompts.dart';
import 'package:kotoba/src/core/brain/suggest_reply.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_checks.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';

void main() {
  late Directory tmp;
  late PackContent content;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pack_content');
    final refs = '${tmp.path}/references';
    final pack = LanguagePack.engJp;
    // Seed the folder the way the app does, then read it back through the
    // loader. Seeding and reading separately matters: a test that only checks the
    // seed proves the JSON is shaped right, not that the app can consume it.
    await PackStore(refs).ensure(pack, levelSeed: '{"levels": []}');
    content = PackContent(PackStore(refs), pack);
    await content.load();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Map<String, dynamic> roleplayJson() =>
      jsonDecode(LanguagePack.engJp.roleplayJson!) as Map<String, dynamic>;
  Map<String, String> toolPromptsJson() =>
      (jsonDecode(LanguagePack.engJp.toolPromptsJson!) as Map)
          .cast<String, String>();

  group('the five files exist', () {
    test('every one is seeded into a fresh folder', () async {
      for (final f in [
        'roleplay.json',
        'tool-prompts.json',
        'user-voice.json',
        'checks.json',
      ]) {
        expect(File('${tmp.path}/references/eng-jp/$f').existsSync(), isTrue,
            reason: '$f was not seeded');
      }
    });

    test('and every seeded file parses or is plain text', () {
      for (final f in ['roleplay.json', 'tool-prompts.json', 'user-voice.json',
        'checks.json']) {
        final raw = File('${tmp.path}/references/eng-jp/$f').readAsStringSync();
        expect(() => jsonDecode(raw), returnsNormally, reason: '$f is not JSON');
      }
    });
  });

  group('roleplay.json — the intro the USER reads', () {
    test('is byte-identical to the shipped intro template', () {
      expect(roleplayJson()['intro'],
          LanguagePack.engJp.roleplayIntroTemplate);
    });

    test('renders the exact sentence the user saw before', () {
      // The one text a user reads verbatim at the start of every roleplay. If it
      // changed, every session would open slightly differently.
      const s = RpScenario(
        setting: 'cafe',
        llmRole: 'barista',
        userRole: 'customer',
        settingDescription: 'a customer walks in',
      );
      expect(
        buildIntro(s, template: content.introTemplate()),
        "Let's role-play in a cafe. I'm the barista, you're the customer. "
        'Does that work, or would you rather choose a different setting?',
      );
    });

    test('the file holds EXACTLY the two strings the app sends', () {
      // The 13 other initiator candidates are QC measurement history. They live
      // in roleplay_initiators.dart for the harness that picked the winner, and
      // deliberately NOT in a file the user edits: four prompts where one is sent
      // is a trap, and a user who edits the wrong one gets no change and no
      // warning.
      expect(roleplayJson().keys.toSet(), {'intro', 'initiator'});
    });

    test('the initiator is byte-identical to the measured one', () {
      expect(roleplayJson()['initiator'], activeInitiatorTemplate);
      expect(roleplayJson()['initiator'], rpInitiatorVariantM,
          reason: 'the shipped active initiator is M, measured by roleplay_qc');
    });

    test('the QC candidates still exist in Dart, for the harness', () {
      // They are measurement history, not app data — so they must stay runnable
      // without being shipped in the pack. If this ever fails, a future re-measure
      // cannot be done and the reason is gone.
      expect(rpInitiatorVariants2, hasLength(14));
      expect(approvalPromptVariants, hasLength(5));
      expect(createSettingPromptVariants, hasLength(4));
    });

    test('the initiator renders identically through the pack', () {
      const s = RpScenario(
        setting: 'train station',
        llmRole: 'station attendant',
        userRole: 'traveller',
        settingDescription: 'a traveller asks for help',
      );
      final viaPack = buildInitiator(s, template: content.initiatorTemplate());
      final viaConst = buildInitiatorFrom(activeInitiatorTemplate, s);
      expect(viaPack, viaConst);
      expect(viaPack, isNotEmpty);
    });

    test('a MISSING initiator falls back rather than sending nothing', () async {
      // Half a roleplay is worse than an English one: the model would get an empty
      // initiator with every placeholder unfilled, and the session opens in no
      // language at all.
      final dir = Directory('${tmp.path}/references/eng-jp');
      await File('${dir.path}/roleplay.json')
          .writeAsString('{"intro": "ONLY THE INTRO"}');
      final c = PackContent(PackStore('${tmp.path}/references'),
          LanguagePack.engJp);
      await c.load();
      expect(c.introTemplate(), 'ONLY THE INTRO',
          reason: 'the half that IS written must still be used');
      expect(c.initiatorTemplate(), activeInitiatorTemplate);
      expect(c.hasOwnInitiator, isFalse);
    });

    test('an EMPTY initiator falls back too', () async {
      // A file saved with a trailing newline on an untouched key is the shape an
      // editor produces, and "" is falsy enough to pass a null check.
      await File('${tmp.path}/references/eng-jp/roleplay.json')
          .writeAsString('{"initiator": "   "}');
      final c = PackContent(PackStore('${tmp.path}/references'),
          LanguagePack.engJp);
      await c.load();
      expect(c.initiatorTemplate(), activeInitiatorTemplate);
      expect(c.hasOwnInitiator, isFalse);
    });
  });

  group('tool-prompts.json — the two HIDDEN calls', () {
    test('the active approval prompt is byte-identical to the const', () {
      expect(toolPromptsJson()['approval'], approvalToolPrompt);
      expect(toolPromptsJson()['approval'], approvalPromptVariantB);
    });

    test('the active extractor is byte-identical to the const', () {
      expect(toolPromptsJson()['create_setting'], createSettingToolPrompt);
      expect(toolPromptsJson()['create_setting'], createSettingPromptVariantB);
    });

    test('a missing key falls back to the shipped prompt', () async {
      // The file holds two keys and the loader reads two keys. There is no
      // lettered fallback any more, which is the point: the QC candidates stayed
      // in Dart, so a pack author editing this file edits exactly what is sent.
      await File('${tmp.path}/references/eng-jp/tool-prompts.json')
          .writeAsString('{"approval": "ONLY THE APPROVAL"}');
      final c = PackContent(PackStore('${tmp.path}/references'),
          LanguagePack.engJp);
      await c.load();
      expect(c.approvalPrompt(_FakeScenario(), 'yes'),
          'ONLY THE APPROVAL');
      expect(c.createSettingPrompt('bakery'), createSettingToolPrompt,
          reason: 'the key that was not written falls back');
    });

    test('the ACTIVE tool prompts contain NO placeholders at all', () {
      // MEASURED, and worth recording because I got it wrong by reading the
      // source with a parser that ran past the alias to the next string literal:
      //
      //   approvalToolPrompt      (variant B)  497 chars, NO placeholders
      //   createSettingToolPrompt (variant B)  635 chars, NO placeholders
      //   approvalPromptVariantA   624 chars, NO placeholders
      //   approvalPromptVariantC   371 chars, {message}
      //   approvalPromptVariantD   549 chars, {setting} {llm_role} {user_role} {message}
      //   approvalPromptVariantE   603 chars, {message}
      //
      // So `replaceAll('{message}', userText)` was a NO-OP for the shipped pack,
      // before this stage and after it. The user text reaches the model as a
      // separate `user` turn in `_runTool`'s message list, not substituted into
      // the system prompt. Substitution is therefore a pack-author convenience for
      // variants that want it, not a mechanism the shipped prompts rely on -- and
      // the substitution list is deliberately NOT derived from the shipped text,
      // so a pack may use any of the four.
      for (final p in [approvalToolPrompt, createSettingToolPrompt]) {
        expect(RegExp(r'\{\w+\}').hasMatch(p), isFalse,
            reason: 'the active prompt unexpectedly has a placeholder');
      }
      expect(approvalPromptVariantD, contains('{setting}'));
      expect(approvalPromptVariantD, contains('{llm_role}'));
      expect(approvalPromptVariantD, contains('{user_role}'));
      expect(approvalPromptVariantD, contains('{message}'));
    });

    test('and the loader substitutes all four when a pack DOES use them',
        () async {
      // The pack-author case the shipped prompts never exercise.
      final dir = Directory('${tmp.path}/references/eng-jp');
      await File('${dir.path}/tool-prompts.json').writeAsString(
          '{"approval":"{setting}|{llm_role}|{user_role}|{message}"}');
      final c = PackContent(PackStore('${tmp.path}/references'),
          LanguagePack.engJp);
      await c.load();
      expect(
        c.approvalPrompt(
            const RpScenario(
              setting: 'pharmacy',
              llmRole: 'chemist',
              userRole: 'customer',
              settingDescription: 'x',
            ),
            'yes please'),
        'pharmacy|chemist|customer|yes please',
      );
    });

    test('both prompts fill every placeholder the tools rely on', () {
      const s = RpScenario(
        setting: 'pharmacy',
        llmRole: 'chemist',
        userRole: 'customer',
        settingDescription: 'asks for painkillers',
      );
      // The ACTIVE prompts declare no placeholders, so this asserts the
      // substitution is a no-op and the prompt arrives verbatim -- which is what
      // the model received before this stage.
      expect(content.approvalPrompt(s, 'yes please'), approvalToolPrompt);
      // ...which is why the user text arrives as a separate turn, not here.
      expect(content.createSettingPrompt('let us do a bakery'),
          createSettingToolPrompt,
          reason: 'the active extractor declares no placeholders either');


    });
  });

  group('user-voice.json — the fallback chips', () {
    test('both pools are byte-identical to the consts', () {
      final d = jsonDecode(LanguagePack.engJp.userVoiceJson!) as Map;
      expect((d['roleplay'] as List).cast<String>(), userVoicePool);
      expect((d['free'] as List).cast<String>(), genericFallbackPool);
      expect(userVoicePool, hasLength(6));
    });

    test('and read back through the loader', () {
      expect(content.userVoicePool(), userVoicePool);
      expect(content.genericFallbackPool(), genericFallbackPool);
    });

    test('an empty pool falls back rather than crashing the chip', () async {
      // `_fallbackSuggestion` indexes pool[epoch % length]; an empty pool divides
      // by zero, and it only runs when a tool already failed.
      final dir = Directory('${tmp.path}/references/eng-jp');
      await File('${dir.path}/user-voice.json')
          .writeAsString('{"roleplay": [], "free": []}');
      final c = PackContent(PackStore('${tmp.path}/references'),
          LanguagePack.engJp);
      await c.load();
      expect(c.userVoicePool(), userVoicePool,
          reason: 'empty is not "no chips", it is a crash');
      expect(c.genericFallbackPool(), genericFallbackPool);
    });
  });

  group('checks.json — the behavioural rules', () {
    test('the lists are byte-identical to the shipped ones', () {
      final d = jsonDecode(LanguagePack.engJp.checksJson!) as Map;
      expect((d['romaji'] as List).cast<String>(),
          PackChecks.defaultRomajiPatterns);
      expect((d['hallucinations'] as List).cast<String>(),
          PackChecks.defaultHallucinationBlocklist);
      expect(PackChecks.defaultRomajiPatterns, hasLength(43));
      expect(PackChecks.defaultHallucinationBlocklist, hasLength(9));
    });

    test('the approval words and suggestion phrases come through', () {
      final d = jsonDecode(LanguagePack.engJp.checksJson!) as Map;
      final words = (d['approval_words'] as List).cast<String>();
      expect(words, containsAll(['yes', 'ok', 'はい', 'いいよ', 'うん']));
      // Sorted, so a diff of the file is readable rather than hash-ordered.
      final sorted = [...words]..sort();
      expect(words, sorted);
      expect((d['suggestion_phrases'] as List).cast<String>(),
          roleplayPhrases);
    });

    test('the loader keeps the shipped lists when the file omits them',
        () async {
      await File('${tmp.path}/references/eng-jp/checks.json')
          .writeAsString('{}');
      final c = PackContent(PackStore('${tmp.path}/references'),
          LanguagePack.engJp);
      await c.load();
      // "No checks" is a silent failure: the translate chip appears on every
      // bubble and the call can never succeed. The shipped lists are the floor.
      expect(c.checks().romajiPatterns, PackChecks.defaultRomajiPatterns);
      expect(c.checks().hallucinationBlocklist,
          PackChecks.defaultHallucinationBlocklist);
    });

    test('and the target gate still works after a round trip', () {
      expect(content.checks().hasAnyTarget('こんにちは'), isTrue);
      expect(content.checks().hasAnyTarget('hello'), isFalse);
    });
  });

  group('no runtime path reads these consts directly', () {
    // The check is by IDENTIFIER, not by filename-in-quotes. The Stage 5 gate
    // used the latter and missed an interpolated path that was failing silently.
    test('the pack, the loader, and the QC harness are the only readers',
        () {
      const allowed = {
        'lib/src/core/lang/language_pack.dart', // the seed: it IS the consts
        'lib/src/core/lang/pack_content.dart', // the loader's fallbacks
        'lib/src/core/brain/roleplay/roleplay_initiators.dart', // the definitions
        'lib/src/core/brain/roleplay/tool_prompts.dart', // the definitions
        'lib/src/core/brain/roleplay/roleplay_tools.dart', // the null-pack path
        'lib/src/core/brain/roleplay/scenario.dart', // the null-template path
        'lib/src/core/brain/compaction/scene_reviewer.dart', // definitions
        'lib/src/core/brain/suggest_reply.dart', // the definitions
        'lib/src/core/brain/correct_reply.dart', // correctPromptFallback
        'lib/src/core/stt/hallucination.dart', // the shipped defaults
        'tool/roleplay_qc.dart', // the harness that chose the winners
        'tool/roleplay_eval.dart', // ditto; the names appear in its log lines
        // `_content` is null before boot and in tests that never build a pack, and
        // the chip indexes the pool it returns -- so a null there must fall back
        // rather than throw. Pinned below, because a fallback that stops being one
        // is exactly the sort of thing that reads as working right up until a
        // custom pack is used.
        'lib/src/features/chat/chat_page.dart',
      };
      const names = [
        'activeInitiatorTemplate',
        'approvalToolPrompt',
        'createSettingToolPrompt',
        'roleplayPhrases',
        'roleplayApprovalWords',
        'userVoicePool',
        'genericFallbackPool',
        'sceneReviewTemplate',
      ];
      final offenders = <String>[];
      for (final f in _dartFilesIn('lib').followedBy(_dartFilesIn('tool'))) {
        final rel = f.path.replaceAll('\\', '/');
        if (allowed.contains(rel)) continue;
        for (final line in _codeLines(f)) {
          for (final n in names) {
            if (RegExp('(^|[^A-Za-z_.])$n([^A-Za-z_]|\$)').hasMatch(line)) {
              offenders.add('$rel: $line.trim()');
            }
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'these bypass the pack folder, so a user editing the file for '
              'their pair would see no effect:\n${offenders.join("\n")}');
    });

    test('the two chip-pool fallbacks are still there, and still shaped this way',
        () {
      final src =
          File('lib/src/features/chat/chat_page.dart').readAsStringSync();
      expect(src, contains('_content?.userVoicePool() ?? userVoicePool'));
      expect(src, contains('_content?.genericFallbackPool() ?? genericFallbackPool'),
          reason: 'the chip indexes the pool it returns; a null here throws');
    });

    test('and no runtime path reads a pack file WITHOUT the resolver', () {
      // The interpolated-path bug, pinned by construction. Any read of a
      // references file must go through a pack object.
      const allowed = {
        'lib/src/core/lang/pack_resolver.dart',
        'lib/src/core/lang/pack_store.dart',
        'lib/src/core/lang/pack_content.dart',
        'lib/src/core/lang/language_pack.dart',
        'lib/src/core/lang/pair_registry.dart',
      };
      final offenders = <String>[];
      for (final f in _dartFilesIn('lib')) {
        final rel = f.path.replaceAll('\\', '/');
        if (allowed.contains(rel)) continue;
        for (final line in _codeLines(f)) {
          // Any construction of a path under the references dir by hand.
          if (RegExp(r'(referencesDir|packDir|refsDir)\s*[/)]?\s*\+?\s*["\x27]'
                  r'[\w.-]*\.(md|json|jsonl)')
              .hasMatch(line)) {
            offenders.add('$rel: ${line.trim()}');
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'a hand-built references path will silently stop resolving '
              'when the layout changes — that is the bug this found:\n'
              '${offenders.join("\n")}');
    });
  });

  group('a pack that wrote its own texts gets its own texts', () {
    // The actual point of the stage, asserted end to end.
    test('every string a pair switch would use comes from the folder', () async {
      final refs = '${tmp.path}/refs2';
      const s = RpScenario(
        setting: 'bakery',
        llmRole: 'baker',
        userRole: 'customer',
        settingDescription: 'orders bread',
      );

      final pack = // Native Russian, learning English: id 'ru-en'.
      LanguagePack.discovered(target: 'en', native: 'ru');
      await Directory('$refs/ru-en').create(recursive: true);
      await File('$refs/ru-en/roleplay.json').writeAsString(const JsonEncoder()
          .convert({
        'intro': 'Давай разыграем в {setting}. Я — {llm_role}, ты — {user_role}.',
        'initiator': 'Сыграй в {setting}: ты {llm_role}, я {user_role}.',
      }));
      await File('$refs/ru-en/tool-prompts.json')
          .writeAsString(const JsonEncoder().convert({
        'approval': 'Одобрил? {message}',
        'create_setting': 'Извлеки: {message}',
      }));
      await File('$refs/ru-en/user-voice.json').writeAsString(
          '{"roleplay": ["давай"], "free": ["ok"]}');

      final c = PackContent(PackStore(refs), pack);
      await c.load();

      expect(buildIntro(s, template: c.introTemplate()),
          'Давай разыграем в bakery. Я — baker, ты — customer.');
      expect(buildInitiator(s, template: c.initiatorTemplate()),
          'Сыграй в bakery: ты baker, я customer.');
      expect(c.approvalPrompt(s, 'да'), 'Одобрил? да');
      expect(c.createSettingPrompt('давай печь'), 'Извлеки: давай печь');
      expect(c.userVoicePool(), ['давай']);
      expect(c.genericFallbackPool(), ['ok']);
      // And NOT the English.
      expect(c.introTemplate(), isNot(contains("Let's role-play")));
      expect(c.initiatorTemplate(), isNot(contains(activeInitiatorTemplate)));
      expect(c.hasOwnInitiator, isTrue);
    });

    test('a pack that wrote NOTHING falls back to the shipped English',
        () async {
      // The other half, and the reason the fallbacks exist: a half-written pack
      // still produces a working session instead of a blank character.
      final refs = '${tmp.path}/refs3';
      final c = PackContent(PackStore(refs),
          // Native Russian, learning English: id 'ru-en'.
      LanguagePack.discovered(target: 'en', native: 'ru'));
      await c.load();
      expect(c.introTemplate(), LanguagePack.engJp.roleplayIntroTemplate);
      expect(c.initiatorTemplate(), activeInitiatorTemplate);
      expect(c.userVoicePool(), userVoicePool);
      expect(c.approvalPrompt(_FakeScenario(), 'yes'),
          approvalToolPrompt.replaceAll('{message}', 'yes'));
    });
  });
}

/// A scenario with no disk dependency, for the tool-prompt probes.
class _FakeScenario implements RpScenarioLike {
  @override
  String get setting => 'probe-setting';
  @override
  String get llmRole => 'probe-role';
  @override
  String get userRole => 'probe-user';
  @override
  String get settingDescription => 'probe-description';
}

/// Source lines with comments removed, so a doc reference is not a use.
Iterable<String> _codeLines(File f) sync* {
  for (final line in f.readAsLinesSync()) {
    final t = line.trimLeft();
    if (t.startsWith('//')) continue;
    yield line;
  }
}

Iterable<File> _dartFilesIn(String dir) sync* {
  final d = Directory(dir);
  if (!d.existsSync()) return;
  for (final e in d.listSync(recursive: true)) {
    if (e is File && e.path.endsWith('.dart')) yield e;
  }
}
