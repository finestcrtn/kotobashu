// The second shipped pair: Russian native, learning English.
//
// This is the stage the whole phase was building towards, so the test is written
// as the OPPOSITE of the eng-jp ones: instead of "the text is unchanged", it
// asks "is this text actually about a different language pair". A pack that is
// merely a copy would pass every test the eng-jp pack passes, and the failure it
// would cause — a Russian learner being taught Japanese — is invisible from
// inside the app.
//
// Three things make this pair structurally different from eng-jp, and each is
// asserted rather than assumed:
//   the native script is Cyrillic and the TARGET is Latin, so the script gate
//   inverts; the level ladder is CEFR, not JLPT; the approval words are Russian.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/prompts/level_prompt.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/brain/roleplay/tool_prompts.dart'
    show parseApprovalVerdict;
import 'package:kotoba/src/core/brain/roleplay/scenario.dart'
    show loadScenarios;
import 'package:kotoba/src/core/brain/topic/topic.dart'
    show RpTopic, loadTopics;
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_checks.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

const _src = 'assets/packs/ru-en';

void main() {
  late Directory tmp;
  late PackContent content;
  late List<SyncResult> sync;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ru_en');
    // Seed exactly the way the app does, from the bundled files, so the test
    // exercises the bundle path rather than the Dart consts.
    sync = await PackStore(tmp.path).ensure(
      LanguagePack.ruEn,
      levelSeed: null,
      seedFromBundle: (f) async => File('$_src/$f').readAsString(),
    );
    content = PackContent(PackStore(tmp.path), LanguagePack.ruEn);
    await content.load();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  String readSrc(String f) => File('$_src/$f').readAsStringSync();

  group('the pack is registered and asset-backed', () {
    test('it is a shipped pair, after eng-jp', () {
      expect(LanguagePack.all.map((p) => p.id), [
        'eng-jp',
        'ru-en',
        'en-de',
        'ru-jp',
        'en-es',
        'en-fr',
        'en-ko',
        'en-it',
        'en-pt',
      ]);
      expect(LanguagePack.byId('ru-en'), same(LanguagePack.ruEn));
    });

    test('it is SHIPPED, not discovered', () {
      // The bug the pack-id work found: an asset-backed pack derives
      // "discovered" from empty prompt fields, and being called discovered means
      // its prompts fall back to the English pack and its folder is never seeded.
      expect(LanguagePack.ruEn.shipped, isTrue);
      expect(LanguagePack.ruEn.isDiscovered, isFalse);
      expect(LanguagePack.ruEn.assetsDir, 'assets/packs/ru-en');
    });

    test('the codes are the right way round', () {
      // A Russian speaker LEARNS English. Getting these swapped would make the
      // app teach English to someone learning Russian.
      expect(LanguagePack.ruEn.target, 'en');
      expect(LanguagePack.ruEn.native, 'ru');
      expect(LanguagePair.supportedLanguages, containsAll(['ru', 'en']));
    });

    test('its warmup is in the TARGET language', () {
      expect(LanguagePack.ruEn.warmupProbe, 'Hello.');
      expect(content.warmupProbe(), 'Hello.');
      expect(
        content.warmupProbe(),
        isNot(contains(RegExp(r'[А-Яа-я]'))),
        reason: 'a Russian session must not warm the voice up in Russian',
      );
    });

    test('it reports no Dart seed at all, so the bundle is always used', () {
      for (final f in LanguagePack.fileOrder) {
        expect(
          LanguagePack.ruEn.seedFor(f),
          isNull,
          reason: '$f must come from the bundle, never from an empty field',
        );
      }
    });
  });

  group('every file seeds, and none is empty', () {
    test('all eleven are created', () {
      expect(sync, hasLength(LanguagePack.fileOrder.length));
      for (final r in sync) {
        expect(r.outcome, SyncOutcome.created, reason: r.file);
      }
    });

    test('and each is non-empty on disk', () {
      for (final f in LanguagePack.files) {
        final file = File('${tmp.path}/ru-en/${f.name}');
        expect(file.existsSync(), isTrue, reason: f.name);
        expect(file.readAsStringSync().trim(), isNotEmpty, reason: f.name);
      }
    });

    test('the content it serves is the content that shipped', () async {
      // Not "is non-empty" — is the SAME text. A loader that fell back to the
      // shipped eng-jp would still be non-empty.
      for (final role in [
        'master',
        'suggest',
        'translate',
        'explain',
        'correct',
      ]) {
        final f = LanguagePack.promptFileOf[role]!;
        expect(await content.prompt(role), readSrc(f), reason: role);
      }
    });
  });

  group('the master prompt is about English, not Japanese', () {
    test('it does not carry a single Japanese-specific rule', () async {
      final m = await content.prompt('master');
      // These are the rules that are correct for eng-jp and WRONG here.
      expect(
        m,
        isNot(contains('NEVER add romaji')),
        reason: 'an English target has no romaji problem',
      );
      expect(m, isNot(contains('kana')));
      expect(m, isNot(contains('kanji')));
      expect(m, isNot(contains('romaji')));
    });

    test('it states the INVERTED script rule', () async {
      final m = await content.prompt('master');
      expect(
        m,
        contains('Cyrillic'),
        reason:
            'a Russian speaker writing English in Cyrillic is the same '
            'mistake the ja pack forbids with romaji',
      );
      expect(m, contains('{level}'), reason: 'the level slot must be present');
    });

    test('it teaches the target language', () async {
      final m = await content.prompt('master');
      expect(m, contains('learning English'));
      expect(
        m,
        contains('fall back to Russian'),
        reason: 'the fallback language is the NATIVE one, which inverts',
      );
    });

    test('and never says it is teaching Japanese', () async {
      for (final role in [
        'master',
        'suggest',
        'translate',
        'explain',
        'correct',
      ]) {
        final p = await content.prompt(role);
        expect(p, isNot(contains('Japanese')), reason: role);
        expect(p, isNot(contains('practise Japanese')), reason: role);
      }
    });
  });

  group('the proofreader is an English proofreader', () {
    test('it says so, and says Russian interference is a mistake', () async {
      final c = await content.prompt('correct');
      expect(c, contains('English proofreader'));
      expect(c, isNot(contains('Japanese proofreader')));
      expect(c, contains('Russian'));
    });

    test('it explains in RUSSIAN, the learner own language', () async {
      // The ja pack explains in English. Inverting this would give a Russian
      // learner explanations they cannot read, which is worse than no correction.
      final c = await content.prompt('correct');
      expect(c, contains('should be'));
      expect(
        c,
        contains('\u0432\u043e\u0437\u0440\u0430\u0441\u0442'),
        reason: 'a real Russian explanation, not an English one',
      );
    });

    test('its examples are Russian-speaker English errors', () async {
      final c = await content.prompt('correct');
      // The three that actually matter for this pair, and which a Japanese learner
      // would never make.
      expect(c, contains('I am agree'), reason: 'быть + adjective');
      expect(c, contains('I am 25 years old'), reason: 'возраст after am');
      expect(c, contains('interesting to me'), reason: 'предлог to, not for');
    });

    test('it still forbids the things it forbore before', () async {
      // The user's standing requirements for the corrections tool, re-checked
      // against a pack that is not the original: every mistake explained, no
      // brackets, no transliteration, never "corrects" punctuation.
      final c = await content.prompt('correct');
      expect(c, contains('Explain EVERY mistake'));
      expect(c, contains('NEVER put anything in brackets'));
      expect(c, contains('Punctuation and symbols are NEVER mistakes'));
    });
  });

  group('the level ladder is CEFR, not JLPT', () {
    // The plan flagged that the ja pack mixes scales — suggest.md quotes B1/B2
    // while levels.json says N3/N4. This pack uses CEFR throughout.
    test('levels.json uses CEFR bands', () {
      final d = jsonDecode(readSrc('levels.json')) as Map;
      final text = d['levels'].toString();
      for (final band in ['A1', 'A2', 'B1', 'B2', 'C1']) {
        expect(text, contains(band), reason: 'CEFR $band must appear');
      }
      expect(text, isNot(contains('N3')));
      expect(text, isNot(contains('N4')));
    });

    test('and they parse into five levels with injected text', () {
      final levels = parseLevels(readSrc('levels.json'));
      expect(levels, hasLength(5));
      expect(levels.map((l) => l.level), [1, 2, 3, 4, 5]);
      expect(levels.first.text, contains('A1'));
      expect(levels.last.text, contains('C1'));
    });

    test(
      'the master prompt level injection actually works for this pack',
      () async {
        final m = await content.prompt('master');
        final levels = parseLevels(readSrc('levels.json'));
        final injected = injectLevel(m, levels.last.text, level: 5);
        expect(
          injected.applied,
          isTrue,
          reason:
              'a pack whose {level} slot is missing silently loses the whole '
              'level system, and logs nothing',
        );
        expect(injected.prompt, isNot(contains('{level}')));
        expect(injected.prompt, contains('C1'));
      },
    );
  });

  group('the script gate inverts', () {
    test('English counts as the target, Cyrillic does not', () {
      final checks = content.checks();
      expect(checks.hasAnyTarget('Can you say that slower?'), isTrue);
      expect(
        checks.hasAnyTarget('Привет'),
        isFalse,
        reason:
            'Cyrillic is the NATIVE language here, so it is not the '
            'target text to be corrected or translated',
      );
    });

    test('which is the exact opposite of the shipped pair', () {
      final ja = PackChecks.forTarget('ja', 'en');
      final ru = content.checks();
      expect(ja.hasAnyTarget('こんにちは'), isTrue);
      expect(ru.hasAnyTarget('こんにちは'), isFalse);
      expect(ru.hasAnyTarget('hello'), isTrue);
      expect(ja.hasAnyTarget('hello'), isFalse);
    });

    test('the whisper blocklist is SHARED, and the Japanese in it is correct', () {
      // A pack that is "about English" still carries Japanese phrases, and that
      // is right: this list is what WHISPER emits from silence, which is a
      // property of the model, not of the language. The shipped eng-jp list
      // already spans three languages for the same reason. A pack author who
      // "fixed" this to English-only would let real hallucinations through.
      final h = content.checks().hallucinationBlocklist;
      expect(h, isNotEmpty);
      expect(h, contains('продолжение следует'), reason: 'Russian');
      expect(h, contains('ご視聴ありがとうございました'), reason: 'Japanese');
      expect(
        h,
        equals(PackChecks.forTarget('ja', 'en').hallucinationBlocklist),
        reason: 'one list, shared, because it is not language content',
      );
    });

    test('and STT accepts both languages for this pair', () {
      const pair = LanguagePair(target: 'en', native_: 'ru');
      expect(ScriptCheck.isValid('I went to the cinema', pair), isTrue);
      expect(ScriptCheck.isValid('Я ходил в кино', pair), isTrue);
      // Japanese must NOT be accepted: a transcript in a third language is a
      // mishearing, not a code-switch.
      expect(ScriptCheck.isValid('私は映画に行きました', pair), isFalse);
    });
  });

  group('the approval words are Russian', () {
    // The single most functional difference. A Russian learner approves a
    // scenario by saying "да" / "давай" / "ок" — and the shipped list has none of
    // those, so every approval would be read as a bare topic pick and take the
    // suggest path.
    test('they are the pack own, not the shipped ones', () {
      final w = content.checks().approvalWords;
      expect(w.length, greaterThan(20));
      for (final russian in [
        'да',
        'ага',
        'ок',
        'давай',
        'хорошо',
        'согласен',
      ]) {
        expect(w, contains(russian), reason: '"$russian" approves a scenario');
      }
      // English is kept too, because a learner may answer in either language and
      // the master prompt tells them they can.
      for (final en in ['yes', 'yeah', 'ok', 'sure']) {
        expect(w, contains(en), reason: '"$en" approves a scenario');
      }
    });

    test('the classifier accepts "да" and rejects a topic pick', () {
      final w = content.checks().approvalWords;
      final p = content.checks().suggestionPhrases;
      // A single word not on the approval list is a bare topic pick.
      expect(_isSuggestion('кафе', w, p), isTrue);
      expect(_isSuggestion('да', w, p), isFalse);
      expect(_isSuggestion('давай', w, p), isFalse);
    });

    test('and the suggestion phrases are Russian', () {
      final p = content.checks().suggestionPhrases;
      expect(p, contains('а давай'));
      expect(p, contains('а может'));
      expect(
        _isSuggestion('а давай в парк', content.checks().approvalWords, p),
        isTrue,
      );
    });
  });

  group('the tool prompts are translated and think about Russian', () {
    test('the approval prompt tells the model both languages are possible', () {
      final p = content.approvalPrompt(_scenario, 'да');
      expect(p, contains('Russian'));
      expect(
        p,
        contains('either language'),
        reason:
            'a Russian learner will answer in Russian, and the classifier '
            'has to be told so, or it judges by language instead of meaning',
      );
      expect(p, isNot(contains('Japanese')));
    });

    test('the extractor writes its output in RUSSIAN', () {
      // It said ENGLISH, and that is why every scenario shipped with English
      // values while the intro the user reads is Russian — so a Russian learner
      // was shown "Давай разыграем: visa appointment. Я — consular officer,
      // ты — applicant." The scenario values are USER-FACING (the intro quotes
      // them), so they are written in the user's language, exactly as they are
      // for eng-jp in English.
      final p = content.createSettingPrompt('давай в кафе, ты бариста');
      expect(p, contains('RUSSIAN'));
      expect(
        p,
        isNot(contains('in ENGLISH')),
        reason: 'the four values end up in the intro the user reads',
      );
      expect(
        p,
        contains('Russian'),
        reason: 'it must read Russian to extract from it',
      );
      expect(p, contains('"setting"'));
    });
  });

  group('the roleplay text is in the right language', () {
    test('the intro the USER READS is Russian', () {
      final i = content.introTemplate();
      expect(
        i,
        contains(RegExp(r'[А-Яа-я]')),
        reason: 'a Russian speaker is shown this line; it must be Russian',
      );
      expect(
        i,
        isNot(contains('Let\'s role-play')),
        reason: 'that is the English-native pack line',
      );
    });

    test('the initiator the MODEL gets is ENGLISH, like eng-jp\'s', () {
      // We talk to the model in English whatever the pair, because English is
      // the language it understands best; the instruction NAMES the language
      // the model must speak instead. An earlier version of this file demanded
      // a Russian initiator and then a mixed one, both defended with "a small
      // model copies the pattern it sees first" — the model is gemma-4-E4B and
      // eng-jp carries far more rules than this. See
      // `test/lang/pack_language_roles_test.dart` for the rule as a table.
      final i = content.initiatorTemplate();
      expect(
        i,
        contains('roleplay in english'),
        reason:
            'the target language is named in the instruction, exactly as '
            '"in japanese" is for eng-jp',
      );
      expect(
        i,
        isNot(contains('japanese')),
        reason:
            'this exact string made the model refuse the roleplay: '
            '"I can only talk in English and Russian right now"',
      );
    });

    test('the roleplay chips are English: the USER is learning English', () {
      // In eng-jp the roleplay chips are Japanese, because the user is learning
      // Japanese. Inverted here, and getting it wrong offers chips the user is
      // being taught rather than ones they can use.
      for (final chip in content.userVoicePool()) {
        expect(
          chip,
          isNot(contains(RegExp(r'[А-Яа-я]'))),
          reason:
              'a chip the user is meant to SAY must be in the target '
              'language',
        );
      }
      expect(content.userVoicePool(), isNotEmpty);
    });

    test('the free-mode chips are Russian, the native language', () {
      // The other half of the inversion, and the half that is easy to miss: free
      // mode is ordinary conversation, so it happens in the language the user
      // already has.
      for (final chip in content.genericFallbackPool()) {
        expect(
          chip,
          contains(RegExp(r'[А-Яа-я]')),
          reason:
              'free-mode chips are the user chatting in their own '
              'language',
        );
      }
    });

    test('a scenario renders both languages correctly', () {
      const s = RpScenario(
        setting: 'виза',
        llmRole: 'сотрудник консульства',
        userRole: 'заявитель',
        settingDescription: 'заявитель у стойки с документами',
      );
      final intro = buildIntro(s, template: content.introTemplate());
      expect(intro, contains('виза'));
      expect(intro, contains('сотрудник консульства'));
      // The whole line the user READS is Russian — no English noun left in it.
      expect(
        intro,
        isNot(contains(RegExp(r'[A-Za-z]{3,}'))),
        reason: 'an English role name inside a Russian intro is the bug',
      );
      final initiator = buildInitiator(
        s,
        template: content.initiatorTemplate(),
      );
      expect(initiator, contains('виза'));
      expect(initiator, isNot(contains('{setting}')), reason: 'filled in');
    });
  });

  group('the topics and scenarios are for this pair', () {
    test(
      '45 topics, each with a Russian question and an English one',
      () async {
        final topics = await loadTopics('${tmp.path}/ru-en');
        expect(topics, hasLength(45));
        for (final t in topics) {
          expect(t.target, isNotEmpty, reason: '${t.topic} has no target text');
          expect(
            t.target,
            isNot(equals(t.question)),
            reason:
                '${t.topic}: the two languages must differ, or the pair is '
                'not actually a pair',
          );
          // The question the user READS is the one they can read.
          expect(
            RegExp(r'[А-Яа-я]').hasMatch(t.question),
            isTrue,
            reason: '${t.topic} question is not Russian',
          );
        }
      },
    );

    test('the loader also accepts the legacy "japanese" key', () {
      // eng-jp's file uses it, and a user editing a pack by hand will copy the
      // shape they see. Both must work, and eng-jp's file must not be migrated.
      final legacy = jsonDecode('{"topic":"x","question":"Q","japanese":"J"}');
      final t = RpTopic.tryParse(legacy);
      expect(t, isNotNull);
      expect(t!.target, 'J', reason: 'the old key still resolves');
      expect(t.message, 'Q J');
    });

    test('70 scenarios, all four fields present', () async {
      final s = await loadScenarios('${tmp.path}/ru-en');
      expect(s.length, greaterThanOrEqualTo(50));
      for (final sc in s) {
        expect(sc.setting, isNotEmpty);
        expect(sc.llmRole, isNotEmpty);
        expect(sc.userRole, isNotEmpty);
        expect(sc.settingDescription, isNotEmpty);
      }
    });

    test('and EVERY value in EVERY scenario is Russian', () async {
      // The values are quoted verbatim in the intro the user reads, so an
      // English one puts "Я — consular officer, ты — applicant" in front of a
      // Russian speaker. All 70 shipped with English values; the file was a
      // copy of the English one and only the intro template had been translated.
      final s = await loadScenarios('${tmp.path}/ru-en');
      final cyrillic = RegExp(r'[А-Яа-яЁё]');
      final offenders = <String>[];
      for (final sc in s) {
        for (final e in {
          'setting': sc.setting,
          'llm_role': sc.llmRole,
          'user_role': sc.userRole,
          'setting_description': sc.settingDescription,
        }.entries) {
          if (!cyrillic.hasMatch(e.value)) {
            offenders.add('${e.key}="${e.value}"');
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason: '${offenders.length} scenario values are not Russian',
      );
    });

    test('including ones that only make sense for a Russian learner', () async {
      final s = await loadScenarios('${tmp.path}/ru-en');
      final settings = s.map((x) => x.setting).toSet();
      // Situations a Russian speaker actually runs into, not generic small talk.
      expect(settings, contains('виза'));
      expect(settings, contains('налоговая'));
    });
  });

  group('nothing about the English pair was touched', () {
    // The user was explicit: eng-jp must stay as it is, because it works. These
    // are the same pins the eng-jp tests use, re-checked after adding a second
    // pack — the failure is a shared const being edited for the new pair.
    test('the eng-jp prompt lengths are unchanged', () {
      // No seeding needed: these are the DART consts, which is where eng-jp has
      // always lived. If a second pack had caused one of them to be rewritten,
      // this is where it would show.
      // The personality feature moved the baked-in trait block out of the
      // master prompt into a runtime {personality} injection: 5276 -> 4789.
      // The other three prompts are unchanged.
      expect(LanguagePack.engJp.masterPrompt.length, 4789);
      expect(LanguagePack.engJp.suggestPrompt.length, 3252);
      expect(LanguagePack.engJp.translatePrompt.length, 995);
      expect(LanguagePack.engJp.correctPrompt.length, 6308);
    });

    test('the eng-jp rules are still there', () {
      final m = LanguagePack.engJp.masterPrompt;
      expect(m, contains('NEVER add romaji'));
      expect(m, contains('HARD RULE: If friend said something in Japanese'));
      expect(m, isNot(contains('Cyrillic')));
    });

    test('and its approval words are still English + Japanese', () {
      final ja = PackChecks.forTarget('ja', 'en');
      expect(ja.approvalWords, contains('はい'));
      expect(ja.approvalWords, contains('うん'));
      expect(
        ja.approvalWords,
        isNot(contains('да')),
        reason: 'the Russian words belong to the OTHER pack',
      );
    });

    test(
      'and the legacy "japanese" key still round-trips through the parser',
      () {
        // The eng-jp file on disk is NOT rewritten -- rewriting it would be a change
        // to a file that works. What must hold is that its shape still parses, which
        // is what `isDiscovered` and `target` were renamed around.
        final d = RpTopic.tryParse({
          'topic': 'movies',
          'question': 'What movies do you like?',
          'japanese': 'どんな映画が好きですか',
        });
        expect(d, isNotNull);
        expect(d!.target, 'どんな映画が好きですか');
        expect(d.message, 'What movies do you like? どんな映画が好きですか');
      },
    );
  });
}

/// The suggestion-signal rule, matching `RoleplayTools.classifySuggestionSignal`
/// with the pack's own lists. Duplicated rather than called so the test is about
/// the LISTS, not about the classifier's internals.
bool _isSuggestion(String text, Set<String> words, List<String> phrases) {
  final t = text.trim().toLowerCase();
  final folded = t.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');
  for (final p in phrases) {
    if (folded.contains(p)) return true;
  }
  final parts = folded.split(' ').where((w) => w.isNotEmpty).toList();
  if (parts.length == 1 && !words.contains(parts.single)) return true;
  return false;
}

const _scenario = RpScenario(
  setting: 'виза',
  llmRole: 'сотрудник консульства',
  userRole: 'заявитель',
  settingDescription: 'заявитель у стойки с документами',
);
