import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_checks.dart';

/// The user's report, taken from the debug log of their real session:
///
///   RP-START: picked «химчистка»
///   RP-TOOL-APPROVE: raw=«yes» parsed=true
///   RP-DECISION: suggest path (verdict=true signal=true)
///   RP-DECISION: suggest → extracted «undefined»
///   RP: initiator=«... scene: undefined. you are the undefined ...»
///   BRAIN-REPLY: «Okay. I'm ready. What should we talk about first?»
///
/// They tapped the approve chip, the model agreed, and the scenario they had
/// just approved was thrown away — so the model was asked to roleplay
/// "undefined" and helpfully asked what to talk about instead.
///
/// Three separate defects in that one line, and each had a plausible story
/// attached to it that made it survive review.
void main() {
  // The pack's OWN lists, read from its shipped checks.json. Using
  // `PackChecks.forTarget` here would silently substitute the English defaults
  // for a non-ja pair, and the whole point is that the Russian phrases collide
  // with the Russian approvals.
  PackChecks _ruChecks() {
    final d = jsonDecode(
            File('assets/packs/ru-en/checks.json').readAsStringSync())
        as Map<String, dynamic>;
    return PackChecks(
      target: 'en',
      native: 'ru',
      approvalWords: (d['approval_words'] as List).cast<String>().toSet(),
      suggestionPhrases: (d['suggestion_phrases'] as List).cast<String>(),
    );
  }

  final ru = _ruChecks();

  bool isSuggestion(String text) => RoleplayTools.classifySuggestionSignal(
        text,
        phrases: ru.suggestionPhrases,
        approvalWords: ru.approvalWords,
      );

  group('an approval that looks like a suggestion', () {
    // The substring bug. "а давай" means "how about" — a genuine suggestion —
    // and it is a SUBSTRING of "да давай" ("yes, let's"), because Russian writes
    // the two with the same letters in the same order.
    test('«Да, давай!» is an approval, not a suggestion', () {
      expect(isSuggestion('Да, давай!'), isFalse);
    });

    test('and so is every approval form in the pack', () {
      const approvals = [
        'да', 'ага', 'ок', 'окей', 'хорошо', 'согласен', 'давай', 'давайте',
        'погнали', 'поехали', 'начнём', 'отлично',
        'да, давай', 'да, ок', 'да, хорошо', 'ок, давай', 'да, отлично',
        'Хорошо, давай!', 'Отлично, погнали',
      ];
      for (final a in approvals) {
        expect(isSuggestion(a), isFalse,
            reason: '«$a» is an approval and must not read as a suggestion');
      }
    });

    test('every word in approval_words agrees', () {
      // The property that was broken, stated over the whole list instead of one
      // reported phrase. If any word in the pack's own approval list classifies
      // as a suggestion, typing it discards the scenario.
      for (final w in ru.approvalWords) {
        expect(isSuggestion(w), isFalse,
            reason: '«$w» is in approval_words but classified a suggestion');
      }
    });

    test('but a real suggestion still reads as one', () {
      // The fix must not invert the rule: "let's go to the cafe" IS the user
      // proposing something else.
      const suggestions = [
        'а давай в кафе', 'давай в парк', 'давай лучше в магазин',
        'давай тогда в кино', 'а может в море?', 'вместо кафе давай банк',
        'хочу чтобы мы в офисе', 'не хочу, давай на кухне', 'давай на дачу',
      ];
      for (final s in suggestions) {
        expect(isSuggestion(s), isTrue, reason: '«$s» proposes another scene');
      }
    });

    test('every word in suggestion_phrases agrees', () {
      for (final w in ru.suggestionPhrases) {
        expect(isSuggestion(w), isTrue,
            reason: '«$w» is in suggestion_phrases but did not classify as one');
      }
    });

    test('and a bare topic pick still reads as one', () {
      for (final s in ['кафе', 'аэропорт', 'кино', 'дачу', 'школу']) {
        expect(isSuggestion(s), isTrue,
            reason: '«$s» is one word and not an approval');
      }
    });
  });

  group('the same rule for eng-jp', () {
    // The bug was not Russian-specific — the substring test was. This pins that
    // the fix is general and that the working pair still behaves.
    bool engSuggest(String s) => RoleplayTools.classifySuggestionSignal(s);

    test('"yeah" and "yep" alone are approvals, not bare topic picks', () {
      // They read as bare topic picks before: the shipped approval list had
      // "yes" but neither of them, and the bare-topic rule fires on any single
      // unlisted word.
      for (final w in ['yeah', 'yep', 'yup', 'alright']) {
        expect(engSuggest(w), isFalse, reason: '«$w» is plainly an approval');
      }
    });

    test('multi-word approvals are still approvals', () {
      for (final w in ["yeah let's start", 'ok sounds good', 'sure, go',
                       'go ahead', 'agreed', 'okay then go']) {
        expect(engSuggest(w), isFalse, reason: '«$w» approves');
      }
    });

    test('and the shipped suggestions still fire', () {
      for (final s in [
        "let's do a cafe",
        'how about the beach',
        'what about an airport',
        'i want to be a doctor',
        'go to a shop',
      ]) {
        expect(engSuggest(s), isTrue, reason: '«$s» proposes another scene');
      }
    });
  });

  group('a placeholder is not a scenario', () {
    // The second defect. The extractor returned a perfectly VALID JSON object
    // whose every value was the literal string "undefined"; `parseScenarioJson`
    // accepted it because "undefined" is a non-empty string, so the
    // `extracted ?? pending` fallback that should have saved it never ran.
    test('"undefined" in every field is rejected', () {
      expect(
        RoleplayTools.parseScenarioJson(
            '{"setting":"undefined","llm_role":"undefined",'
            '"user_role":"undefined","setting_description":"no scenario provided"}'),
        isNull,
      );
    });

    test('so are the other placeholder words a model reaches for', () {
      for (final bad in ['undefined', 'null', 'none', 'unknown', 'n/a', '-']) {
        expect(
          RoleplayTools.parseScenarioJson(
              '{"setting":"$bad","llm_role":"x","user_role":"y",'
              '"setting_description":"z"}'),
          isNull,
          reason: '"$bad" is not a place',
        );
      }
    });

    test('and in any single field, not only all of them', () {
      expect(
        RoleplayTools.parseScenarioJson(
            '{"setting":"undefined","llm_role":"бариста","user_role":"клиент",'
            '"setting_description":"клиент смотрит меню"}'),
        isNull,
      );
      expect(
        RoleplayTools.parseScenarioJson(
            '{"setting":"кафе","llm_role":"undefined","user_role":"клиент",'
            '"setting_description":"клиент смотрит меню"}'),
        isNull,
      );
    });

    test('while a real scenario is untouched', () {
      final s = RoleplayTools.parseScenarioJson(
          '{"setting":"кафе","llm_role":"бариста","user_role":"клиент",'
          '"setting_description":"клиент зашёл и смотрит на меню"}');
      expect(s, isNotNull);
      expect(s!.setting, 'кафе');
      expect(s.llmRole, 'бариста');
    });

    test('every shipped scenario in both packs still parses', () {
      // The placeholder check must not reject a legitimate short value. Both
      // files walked in full, not sampled.
      var ruCount = 0;
      for (final l in File('assets/packs/ru-en/scenarios.jsonl')
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)) {
        expect(RoleplayTools.parseScenarioJson(l), isNotNull,
            reason: 'a shipped ru-en scenario must parse: $l');
        ruCount++;
      }
      expect(ruCount, 70);

      var jaCount = 0;
      for (final l in scenarioSeedJsonl
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)) {
        expect(RoleplayTools.parseScenarioJson(l), isNotNull,
            reason: 'a shipped eng-jp scenario must parse: $l');
        jaCount++;
      }
      expect(jaCount, 50);
    });
  });

  group('one approve chip, like eng-jp', () {
    List<String> ruChips() {
      final d = jsonDecode(
              File('assets/packs/ru-en/roleplay.json').readAsStringSync())
          as Map<String, dynamic>;
      return (d['approve_replies'] as List).cast<String>();
    }

    test('the Russian pack ships exactly one', () {
      expect(ruChips(), hasLength(1),
          reason: 'four chips that all mean "yes" are noise, and each extra one '
              'is another phrase that can be misread as a suggestion');
    });

    test('and it is Russian, like every other user-facing string', () {
      for (final c in ruChips()) {
        expect(RegExp(r'[А-Яа-яЁё]').hasMatch(c), isTrue);
      }
    });

    test('and tapping it approves', () {
      for (final c in ruChips()) {
        expect(isSuggestion(c), isFalse,
            reason: 'the chip the user taps to approve must approve: «$c»');
      }
    });

    test('eng-jp still has its single chip', () {
      // The Dart const is the floor when roleplay.json is missing, so the
      // default must also be exactly one — the shape ru-en is matching.
      expect(LanguagePack.engJp.roleplayJson, isNotNull);
      final d = jsonDecode(LanguagePack.engJp.roleplayJson!)
          as Map<String, dynamic>;
      final chips = d['approve_replies'];
      // Older shipped JSON may predate the key; either way the floor is one.
      expect(chips == null || (chips as List).length == 1, isTrue);
    });
  });
}