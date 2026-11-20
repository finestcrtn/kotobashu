// The rule, written down and then checked against every shipped pack.
//
//   Text that INSTRUCTS the model is always in English, whatever the pair.
//   Text the USER reads, taps, or receives as behaviour follows the pair.
//
// The second half was the half that kept getting inverted. The first half is
// easy to state and was still broken twice: the ru-en initiator was written in
// Russian, then in English-with-Russian-nouns-wedged-in. Both were mistakes,
// and both were defended rather than tested.
//
// Why English for instructions: it is the language the model understands best,
// so we talk to it in English and name the other languages inside the
// instruction — "reply in russian", "translate to russian", "if the user says
// «да» …".
//
// Why the pair for user-facing text: the roleplay intro never goes near a model
// at all. It is a template rendered straight onto the screen, so a Russian
// learner reading "Давай разыграем: visa appointment. Я — consular officer" is
// simply reading the wrong language, model or no model.
//
// The two halves meet in exactly one place — the scenario values, which are
// interpolated into BOTH the intro (user-facing, native) and the initiator
// (instruction, English). So the initiator is allowed Russian *data* and nothing
// else, which is why its test strips the placeholders rather than the values.
//
// eng-jp is checked by the same table. A rule that only the new pack satisfies
// is not a rule, it is a description.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/topic/topic.dart' show topicSeedJsonl;
import 'package:kotoba/src/core/lang/language_pack.dart';

final _cyrillic = RegExp(r'[А-Яа-яЁё]');
final _latin = RegExp(r'[A-Za-z]');
final _kanaOrKanji = RegExp(r'[぀-ヿ一-鿿]');

/// What a piece of pack content IS, which is the only thing that decides its
/// language.
enum Role {
  /// Read by the model as an instruction. English, always.
  instruction,

  /// Shown to the user verbatim. The native language.
  userFacing,

  /// The language the user is learning. Shown to the user AND used as the
  /// translation/explanation destination.
  target,

  /// Matched against text from any language, so it is multilingual by nature
  /// and must not be pinned to one script.
  multilingual,
}

void main() {
  // --------------------------------------------------------------- the ru pack

  group('ru-en: instructions are English', () {
    test('every prompt file is free of Cyrillic', () {
      // explain.md is deliberately excluded: unlike the other tools, its
      // OUTPUT is in the learner's native language (Russian here), so its
      // instructions and worked examples are Russian too. That is the feature,
      // not a leaked prompt language.
      const files = ['master.md', 'suggest.md', 'translate.md', 'correct.md'];
      for (final f in files) {
        final text = File('assets/packs/ru-en/$f').readAsStringSync();
        expect(
          cyr(unquoted(text)),
          isEmpty,
          reason:
              '$f instructs the model, so its prose is English; the only '
              'Russian allowed is inside quotes, naming the words the model '
              'must recognise. Found "${first80(cyr(unquoted(text)))}"',
        );
      }
    });

    test('the level rules are English', () {
      final d = jsonDecode(
        File('assets/packs/ru-en/levels.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final l in d['levels'] as List) {
        final level = l as Map<String, dynamic>;
        for (final k in ['name', 'text', 'summary', 'blurb']) {
          final v = level[k];
          if (v is! String || v.isEmpty) continue;
          expect(
            cyr(unquoted(v)),
            isEmpty,
            reason: 'levels.json L${level['level']} $k instructs the model',
          );
        }
      }
    });

    test('the tool prompts are English', () {
      final d = jsonDecode(
        File('assets/packs/ru-en/tool-prompts.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final e in d.entries) {
        expect(
          cyr(unquoted(e.value as String)),
          isEmpty,
          reason:
              '${e.key} is a hidden instruction; its prose is English and '
              'its Russian appears only inside quotes',
        );
      }
    });

    test('the initiator is English, once the placeholders are stripped', () {
      final rp = jsonDecode(
        File('assets/packs/ru-en/roleplay.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      // Only the DATA slots may hold Russian: the scenario values. The
      // instruction around them must be English, which is why the slots are
      // removed rather than the values.
      final bare = (rp['initiator'] as String).replaceAll(
        RegExp(r'\{[a-z_]+\}'),
        '',
      );
      expect(
        cyr(unquoted(bare)),
        isEmpty,
        reason:
            'we talk to the model in English and name Russian inside the '
            'instruction',
      );
      expect(
        rp['initiator'],
        contains('roleplay in english'),
        reason:
            'the target language is named in English, as "in japanese" '
            'is for eng-jp',
      );
    });

    test('any Russian left outside quotes is example data and nothing else', () {
      // Guards the exception, in both directions: if this ever fires, the
      // "English prose" rule is being satisfied by something that is neither a
      // glossary entry nor a labelled example. Both kinds are DATA the model is
      // meant to see — which one means English prose does not.
      final text = File('assets/packs/ru-en/master.md').readAsStringSync();
      final offenders = <String>[];
      for (final line in text.split('\n')) {
        if (!line.contains(RegExp(r'[А-Яа-яЁё]'))) continue;
        final bare = line
            .replaceAll(RegExp(r'"[^"]*"'), '')
            .replaceAll(RegExp('«[^»]*»'), '');
        if (bare.contains(RegExp(r'[А-Яа-яЁё]')) &&
            !RegExp(_dataLine).hasMatch(line)) {
          offenders.add(line.trim());
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'unquoted Russian that is neither a glossary entry nor a '
            'labelled example',
      );
    });

    test('and the data-line exception covers the ru-en prompts it is for', () {
      // Without this the exception could be dead code that only the eng-jp side
      // ever exercises, and the next pack to add a glossary would find the
      // exception absent for no visible reason.
      for (final f in ['master.md', 'translate.md', 'correct.md']) {
        final text = File('assets/packs/ru-en/$f').readAsStringSync();
        expect(
          RegExp(_dataLine, multiLine: true).hasMatch(text),
          isTrue,
          reason: '$f is expected to contain at least one data line',
        );
      }
    });

    test('and it names the TARGET language, not the native one', () {
      final rp = jsonDecode(
        File('assets/packs/ru-en/roleplay.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(rp['initiator'], isNot(contains('in russian')));
    });
  });

  group('ru-en: what the user sees is Russian', () {
    test('the intro and the approve chips', () {
      final rp = jsonDecode(
        File('assets/packs/ru-en/roleplay.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(cyr(rp['intro'] as String), isNotEmpty);
      final chips = rp['approve_replies'] as List;
      expect(chips, isNotEmpty);
      for (final c in chips) {
        expect(
          cyr(c as String),
          isNotEmpty,
          reason: '"$c" is a line the USER would say',
        );
      }
    });

    test('every topic question, and every scenario value', () {
      final topics = File('assets/packs/ru-en/topics.jsonl')
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)
          .map((l) => jsonDecode(l) as Map<String, dynamic>);
      for (final t in topics) {
        expect(cyr(t['question'] as String), isNotEmpty);
        expect(
          _latin.hasMatch(t['target'] as String),
          isTrue,
          reason: 'the target text is the English being practised',
        );
      }
      final scen = File('assets/packs/ru-en/scenarios.jsonl')
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)
          .map((l) => jsonDecode(l) as Map<String, dynamic>);
      for (final s in scen) {
        for (final v in s.values) {
          expect(
            cyr(v as String),
            isNotEmpty,
            reason: 'scenario values are quoted in the intro the user reads',
          );
        }
      }
    });

    test(
      'the free-mode chips, which the user taps when chatting as itself',
      () {
        final v = jsonDecode(
          File('assets/packs/ru-en/user-voice.json').readAsStringSync(),
        ) as Map<String, dynamic>;
        for (final c in v['free'] as List) {
          expect(cyr(c as String), isNotEmpty);
        }
        for (final c in v['roleplay'] as List) {
          expect(
            _latin.hasMatch(c as String),
            isTrue,
            reason:
                'roleplay chips are what the user PRACTISES, so they are '
                'the target language',
          );
        }
      },
    );

    test('the approval and suggestion phrases contain native words', () {
      // Bilingual on purpose — a learner code-switches — so this asks only that
      // the native language is represented, not that English is absent.
      final d = jsonDecode(
        File('assets/packs/ru-en/checks.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final key in ['approval_words', 'suggestion_phrases']) {
        final list = d[key] as List;
        expect(
          list.where((e) => cyr(e as String).isNotEmpty),
          isNotEmpty,
          reason:
              '$key is matched against what the user types, so it must '
              'contain native words',
        );
      }
    });
  });

  // ------------------------------------------------------------- both packs

  group('eng-jp satisfies the same table', () {
    // A rule only the new pack satisfies is a description, not a rule. This is
    // the part that would have caught the ru-en initiator immediately, because
    // it asks the same question of the pack that demonstrably works.

    test('its prompts are free of Cyrillic', () {
      for (final p in [
        LanguagePack.engJp.masterPrompt,
        LanguagePack.engJp.suggestPrompt,
        LanguagePack.engJp.translatePrompt,
        LanguagePack.engJp.correctPrompt,
      ]) {
        expect(cyr(unquoted(p)), isEmpty);
      }
    });

    test('its initiator is English and names the target language', () {
      expect(cyr(unquoted(LanguagePack.engJp.activeInitiator)), isEmpty);
      expect(LanguagePack.engJp.activeInitiator, contains('in japanese'));
    });

    test('its intro is ENGLISH — native for that pair, and no Japanese', () {
      // The direct illustration of the rule: the same file is Russian for
      // ru-en and English for eng-jp, because it is shown to the user and never
      // reaches a model.
      final intro = LanguagePack.engJp.roleplayIntroTemplate;
      expect(_latin.hasMatch(intro), isTrue);
      expect(
        _kanaOrKanji.hasMatch(intro),
        isFalse,
        reason: 'the intro is read by the user, who does not read Japanese',
      );
    });

    test('its topic questions are native and its targets are the language '
        'being learnt', () {
      final rows = topicSeedJsonl
          .trim()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .map((l) => jsonDecode(l) as Map<String, dynamic>);
      var n = 0;
      for (final r in rows) {
        // The shipped const still uses the legacy `japanese` key; `target` is
        // the name it resolves to. Accepting only one of them would fail on a
        // rename rather than on a language error, which is the wrong reason.
        final target = (r['target'] ?? r['japanese']) as String;
        expect(
          _kanaOrKanji.hasMatch(target),
          isTrue,
          reason: 'target is Japanese for this pair',
        );
        expect(
          _kanaOrKanji.hasMatch(r['question'] as String),
          isFalse,
          reason: 'the question the user reads must be native — English',
        );
        n++;
      }
      expect(n, 45);
    });
  });

  group('the rule, stated once', () {
    test('a new pack declares which language each file is in', () {
      // The table above is the enforcement. This is the documentation, in the
      // place someone adding a pack will actually read: the shipped folder.
      final readme = File('assets/packs/ru-en/README.md');
      expect(
        readme.existsSync(),
        isTrue,
        reason:
            'a pack folder must say which of its files are instructions '
            'and which are shown to the user',
      );
      final body = readme.readAsStringSync();
      expect(body, contains('English'));
      expect(body, contains('Russian'));
    });
  });
}

/// Cyrillic letters in [s], for failure messages.
String cyr(String s) => s.runes
    .where((r) => r >= 0x0400 && r <= 0x04FF)
    .map(String.fromCharCode)
    .join();

/// [s] with every quoted span removed — `"…"`, `«…»` and `“…”`.
///
/// **This is the whole rule, and the reason it is not simply "no Cyrillic in a
/// prompt file".** An English instruction legitimately CONTAINS Russian: the
/// model has to be shown what Russian looks like, and it has to be told which
/// words mean approval. So `master.md` carries `"yesterday вчера"` as a
/// WRONG-pattern example and `tool-prompts.json` lists «да», «ок», «давай» as
/// things to match. Both are correct, and both are quoted — the prose around
/// them is English. Strip the quotes and what is left must be English.
String first80(String s) => s.length > 80 ? '${s.substring(0, 80)}…' : s;

String unquoted(String s) => s
    .replaceAll(RegExp(r'"[^"]*"'), ' ')
    .replaceAll(RegExp('«[^»]*»'), ' ')
    .replaceAll(RegExp('“[^”]*”'), ' ')
    .replaceAll(RegExp(_dataLine, multiLine: true), ' ');

/// A translation-glossary line: an English term, `=`, and its Russian.
///
/// The first kind of DATA an instruction file may legitimately carry outside
/// quotes. `master.md` has a table of the English interjections a bilingual
/// friend sprinkles in, with the Russian gloss beside each — so Russian is the
/// point of those lines, not an instruction in the wrong language.
///
/// Pinned to this shape deliberately: English on the left of the `=`, and
/// nothing but Russian after it, so the exception cannot quietly widen into
/// "Russian in a sentence, if the sentence looks structured". Quoting the gloss
/// was the alternative and was rejected — these prompts forbid quotes in the
/// output, so quoting an example invites the model to emit them.
final _glossaryLine = r'^-\s*[A-Za-z0-9][^=\n]*=[^=\n]*$';

/// A labelled-example line: `WRONG: …`, `RIGHT: …`, `BAD: …`, `GOOD: …`,
/// `Example: …`.
///
/// The second kind of DATA. `translate.md` demonstrates the output shape with
/// `RIGHT: Сегодня хорошая погода. Я не понимаю.` — Russian, because it is
/// showing the RESULT rather than instructing. Rejected alternative: quoting
/// them, for the reason above.
///
/// The label set is written out rather than derived, so widening it is a
/// deliberate edit with a diff to review.
final _exampleLine = r'^\s*(WRONG|RIGHT|BAD|GOOD|Example)\s*:.*$';

/// Every line of an instruction file that is data rather than instruction.
final _dataLine =
    '^${_glossaryLine.substring(1, _glossaryLine.length - 1)}'
    '|^${_exampleLine.substring(1, _exampleLine.length - 1)}';
