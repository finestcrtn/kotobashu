// Stage 2 gate: the language pack changed NO text.
//
// The whole safety net of this stage is that the pack is a container, not a
// rewrite. A prompt is ~15 000 characters of carefully-tuned prose that was QC'd
// against a model's real failures; "I moved it" and "I reworded it" look
// identical in a diff of the plumbing and are not identical at all to the user.
//
// So this asserts exact character counts, and a few literal anchors that would
// catch a rewrite even if a length happened to be preserved. A full copy of
// every prompt in the test file would drift and rot within a week; lengths plus
// anchors stay true without duplicating anything.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_initiators.dart';
import 'package:kotoba/src/core/brain/roleplay/tool_prompts.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/brain/suggest_reply.dart';
import 'package:kotoba/src/core/brain/topic/topic.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/lookup_backend.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  group('the shipped pack is the eng-jp pair', () {
    test('identifies itself correctly', () {
      expect(LanguagePack.engJp.id, 'eng-jp');
      expect(LanguagePack.engJp.target, 'ja');
      expect(LanguagePack.engJp.native, 'en');
      // The exact list is pinned because the picker derives its built-in
      // languages from it and a silent insertion changes the offered choices.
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
      expect(LanguagePack.byId('eng-jp'), same(LanguagePack.engJp));
      expect(LanguagePack.byId('ru-en'), same(LanguagePack.ruEn));
      expect(LanguagePack.byId('ru-jp'), same(LanguagePack.ruJp));
      expect(LanguagePack.byId('fr-ru'), isNull);
    });

    test('lookup backend is per pair and defaults to the local dictionary', () {
      expect(LanguagePack.engJp.lookupBackend, LookupBackend.dictionary);
      expect(LanguagePack.ruEn.lookupBackend, LookupBackend.dictionary);
      expect(LanguagePack.enDe.lookupBackend, LookupBackend.google);
      // Japanese target with no bundled dictionary: API translation, with the
      // shared Jitendex lexicon used only for word boundaries.
      expect(LanguagePack.ruJp.lookupBackend, LookupBackend.google);
      expect(
        LanguagePack.discovered(target: 'fr', native: 'en').lookupBackend,
        LookupBackend.google,
      );
      // The API direction is target|native, never the pack id.
      expect(LanguagePack.enDe.translationLangPair, 'de|en');
      expect(LanguagePack.ruJp.translationLangPair, 'ja|ru');
    });

    test('its codes are ones the language layer already knows', () {
      // A pack naming a code that ScriptCheck does not know would make every
      // utterance fail the script check, so the two must agree.
      expect(LanguagePair.languageNames[LanguagePack.engJp.target], isNotNull);
      expect(LanguagePair.languageNames[LanguagePack.engJp.native], isNotNull);
      expect(
        LanguagePair.supportedLanguages,
        contains(LanguagePack.engJp.target),
      );
      expect(
        LanguagePair.supportedLanguages,
        contains(LanguagePack.engJp.native),
      );
    });

    test('falls back to the shipped pack for an unknown id', () {
      expect(LanguagePack.fallback, same(LanguagePack.engJp));
    });
  });

  group('prompt text is unchanged — exact lengths', () {
    // Measured before the pack existed. A change here is either a real content
    // edit, which needs its own review, or an accidental one, which is exactly
    // what this catches.
    //
    // Updated when the personality feature moved the baked-in trait block out
    // of this master prompt into a `{personality}` placeholder (the active
    // personality's text is injected at runtime). Only masterPrompt changed:
    // 5276 -> 4789, total 15451 -> 15344. The other three are untouched.
    test('the four prompt consts', () {
      expect(LanguagePack.engJp.masterPrompt.length, 4789);
      expect(LanguagePack.engJp.suggestPrompt.length, 3252);
      expect(LanguagePack.engJp.translatePrompt.length, 995);
      expect(LanguagePack.engJp.correctPrompt.length, 6308);
      expect(
        LanguagePack.engJp.masterPrompt.length +
            LanguagePack.engJp.suggestPrompt.length +
            LanguagePack.engJp.translatePrompt.length +
            LanguagePack.engJp.correctPrompt.length,
        15344,
        reason: 'total prompt characters shipped',
      );
    });

    test('the pack references the consts, it does not copy them', () {
      // Identity, not equality: a copy would drift the moment a const is edited.
      expect(identical(LanguagePack.engJp.masterPrompt, masterPrompt), isTrue);
      expect(
        identical(LanguagePack.engJp.suggestPrompt, suggestPrompt),
        isTrue,
      );
      expect(
        identical(LanguagePack.engJp.translatePrompt, translatePrompt),
        isTrue,
      );
      expect(
        identical(LanguagePack.engJp.correctPrompt, correctPrompt),
        isTrue,
      );
      expect(
        identical(LanguagePack.engJp.explainPrompt, explainPrompt),
        isTrue,
      );
      expect(LanguagePack.engJp.explainPrompt.length, 1552);
    });
  });

  group('prompt text is unchanged — anchors that a rewrite would break', () {
    test('master keeps its Japanese-specific rules', () {
      const m = masterPrompt;
      expect(m, contains('You are NOT an AI, NOT an assistant.'));
      expect(m, contains('NEVER add romaji, furigana'));
      expect(m, contains('HARD RULE: If friend said something in Japanese'));
      expect(m, contains('MUST speak more Japanese but fall back to English'));
      // The 12-entry Japanese interjection glossary.
      expect(m, contains('QUIRK — CASUAL JAPANESE INTERJECTIONS:'));
      expect(m, contains('めんどくさい = such a pain'));
      // The {level} slot, and the rules removed in Phase 20b/20c must STAY gone
      // — a future "tidy up" that puts them back would silently cap every level
      // at beginner again.
      expect(m, contains('{level}'));
      expect(m, isNot(contains('Level is N4')));
      expect(
        m,
        isNot(contains('You MUST explain, introduce, talk in English')),
      );
      expect(m, isNot(contains('NEVER use complicated intermediate Japanese')));
      // The two rules the user chose to KEEP, so a tidy-up does not take them.
      expect(m, contains('MUST speak more Japanese but fall back to English'));
      expect(m, contains('HARD RULE: If friend said something in Japanese'));
      expect(m, isNot(contains('NEVER use complicated intermediate Japanese')));
      expect(m, isNot(contains('Level is N4')));
    });

    test('correct keeps its romaji ban and the two-mistake example', () {
      expect(correctPrompt, contains('strict Japanese proofreader'));
      expect(correctPrompt, contains('romaji'));
      expect(correctPrompt, contains('学校を should be 学校に'));
    });

    test('translate stays Japanese-to-English directional', () {
      expect(translatePrompt, contains('Translate each Japanese portion'));
      expect(translatePrompt, contains('ZERO Japanese characters'));
    });

    test('explain gives chunks only, never a summary or a translation', () {
      expect(explainPrompt, contains('concise Japanese tutor'));
      expect(explainPrompt, contains('One line per chunk'));
      expect(explainPrompt, contains('no summary, no skeleton, no commentary'));
      expect(explainPrompt, contains('NEVER translate the whole message'));
      expect(explainPrompt, isNot(contains('Key points:')));
      expect(explainPrompt, contains('(none)'));
      expect(explainPrompt, contains('{msg}'));
    });

    test('suggest still targets Japanese', () {
      expect(suggestPrompt, contains('practise Japanese'));
    });
  });

  group('pack topic and scenario seed data', () {
    test('topics and scenarios seed from their source consts', () {
      expect(
        identical(LanguagePack.engJp.topicSeedJsonl, topicSeedJsonl),
        isTrue,
      );
      expect(
        identical(LanguagePack.engJp.scenarioSeedJsonl, scenarioSeedJsonl),
        isTrue,
      );
      expect(
        LanguagePack.engJp.topicSeedJsonl
            .split('\n')
            .where((l) => l.trim().isNotEmpty)
            .length,
        65,
      );
      expect(
        LanguagePack.engJp.scenarioSeedJsonl
            .split('\n')
            .where((l) => l.trim().isNotEmpty)
            .length,
        50,
      );
    });

    test('roleplay holds exactly the TWO strings the app sends', () {
      // The 13 other initiator candidates are QC history and live in
      // roleplay_initiators.dart for the harness that picked the winner. They are
      // deliberately NOT in the pack, because roleplay.json is a file the user
      // edits and four prompts where one is sent is a trap.
      expect(LanguagePack.engJp.activeInitiator, activeInitiatorTemplate);
      final d = jsonDecode(LanguagePack.engJp.roleplayJson!) as Map;
      expect(d.keys.toSet(), {'intro', 'initiator'});
      expect(d['intro'], LanguagePack.engJp.roleplayIntroTemplate);
      expect(d['initiator'], activeInitiatorTemplate);
    });

    test('tool-prompts.json holds exactly the TWO prompts the app sends', () {
      // Same reasoning: 4 unused approval candidates and 3 unused extractor
      // candidates stay in tool_prompts.dart, not in a file the user edits.
      final d = jsonDecode(LanguagePack.engJp.toolPromptsJson!)
          .cast<String, String>();
      expect(d.keys.toSet(), {'approval', 'create_setting'});
      expect(d['approval'], approvalToolPrompt);
      expect(d['create_setting'], createSettingToolPrompt);
    });

    test('word lists are the same objects', () {
      expect(LanguagePack.engJp.approvalWords, same(roleplayApprovalWords));
      expect(LanguagePack.engJp.roleplayPhrases, same(roleplayPhrases));
      // The three Japanese approval words are what make this list pair-specific,
      // and they are the reason checks.json has to exist at all.
      expect(LanguagePack.engJp.approvalWords, contains('はい'));
      expect(LanguagePack.engJp.approvalWords, contains('うん'));
    });

    test('user voice pools are the same objects', () {
      expect(LanguagePack.engJp.userVoicePool, hasLength(6));
      expect(
        identical(LanguagePack.engJp.userVoicePool, userVoicePool),
        isTrue,
      );
      expect(
        identical(LanguagePack.engJp.genericFallbackPool, genericFallbackPool),
        isTrue,
      );
    });

    test('the roleplay intro template renders exactly the old sentence', () {
      // The one place the pack changed HOW text is produced, so the output is
      // pinned against a literal. buildIntro is spoken by TTS and replayed from
      // the transcript, so a changed string is audible and persistent.
      const s = RpScenario(
        setting: 'cafe',
        llmRole: 'barista',
        userRole: 'customer',
        settingDescription: 'a customer walks in',
      );
      expect(
        renderRoleplayIntro(LanguagePack.engJp.roleplayIntroTemplate, s),
        "Let's role-play in a cafe. I'm the barista, you're the customer. "
        'Does that work, or would you rather choose a different setting?',
      );
    });

    test('the warmup probe is still Japanese', () {
      expect(LanguagePack.engJp.warmupProbe, '今日は。');
    });
  });

  group('the file list a pack seeds', () {
    test('covers every kind of content, and is de-duplicated', () {
      final f = LanguagePack.fileOrder;
      expect(f.toSet().length, f.length, reason: 'no duplicates');
      expect(f, contains('master.md'));
      expect(f, contains('levels.json'));
      expect(f, contains('topics.jsonl'));
      expect(f, contains('scenarios.jsonl'));
      // meta.json is the bookkeeping file, written by PackMeta rather than
      // seeded from the pack, so it is deliberately NOT in fileOrder.
      expect(f, isNot(contains(LanguagePack.metaFile)));
      expect(LanguagePack.fileOrder, isNot(contains('meta.json')));
    });

    test('every prompt file is mapped to the name the code uses', () {
      // The brain refers to prompts by role ('master'), the disk by file
      // ('master.md'). The mapping is the only bridge, so both directions must
      // agree with promptFiles or a lookup silently misses.
      for (final entry in LanguagePack.promptFileOf.entries) {
        expect(
          LanguagePack.engJp.promptFiles.keys.toList(),
          contains(entry.value),
          reason:
              '${entry.key} maps to ${entry.value}, which the pack does '
              'not seed — the lookup would silently miss',
        );
      }
      expect(LanguagePack.promptFileOf, hasLength(5));
    });
  });
}
