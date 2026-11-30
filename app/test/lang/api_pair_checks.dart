// Shared acceptance harness for every shipped English-native API pair.
//
// This exists because the same class of bug kept recurring: a pack was
// registered, its files existed, and a few "contains some target text" tests
// passed while a prompt told the model to speak the wrong language. The rule
// enforced here is the one in docs/ADDING_A_LANGUAGE_PAIR.md:
//
//   instructions = English, user-facing = English, lesson = target,
//   and NO third language anywhere.
//
// A new pair defines an [ApiPairSpec] and calls [checkApiPair]. Language-
// specific tests go in the same file, next to the spec.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/correction_gate.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/lookup_backend.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/script_check.dart';
import '../support/language_model.dart';

class ApiPairSpec {
  const ApiPairSpec({
    required this.id,
    required this.pack,
    required this.targetName,
    required this.targetLower,
    required this.warmupProbe,
    required this.targetCues,
    required this.foreignTokens,
    required this.seedWords,
    required this.approvalTargetWords,
    required this.suggestionTargetPhrases,
    required this.firstTopicQuestion,
    required this.firstTopicTarget,
    required this.translateTargetExample,
    required this.explainChunk,
    required this.correctWrong,
    required this.correctRight,
    this.hangul = false,
  });

  final String id;
  final LanguagePack pack;
  final String targetName; // 'Spanish'
  final String targetLower; // 'spanish'
  final String warmupProbe;

  /// Distinctive words that MUST occur in target-only fields.
  final List<String> targetCues;

  /// Distinctive phrases of OTHER languages that must not occur ANYWHERE in
  /// the pack. English instruction prose is allowed; these are not English.
  final List<String> foreignTokens;

  final List<String> seedWords;
  final List<String> approvalTargetWords;
  final List<String> suggestionTargetPhrases;
  final String firstTopicQuestion;
  final String firstTopicTarget;
  final String translateTargetExample;
  final String explainChunk;
  final String correctWrong;
  final String correctRight;
  final bool hangul;
}

void checkApiPair(ApiPairSpec s) {
  ensureLanguageModelLoaded();
  final src = 'assets/packs/${s.id}';
  String read(String f) => File('$src/$f').readAsStringSync();
  Map<String, dynamic> readJson(String f) =>
      jsonDecode(read(f)) as Map<String, dynamic>;
  List<Map<String, dynamic>> readJsonl(String f) => read(f)
      .trim()
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .map((l) => jsonDecode(l) as Map<String, dynamic>)
      .toList();

  // Whole-word matching: a bare substring test lets an English word such as
  // "movies" pose as the Spanish cue "es". Hangul is unique to the target
  // script, so it needs no cue word at all.
  bool hasTargetCue(String text) {
    if (s.hangul) return ScriptCheck.profileOf(text).hangul > 0;
    final lower = text.toLowerCase();
    return s.targetCues.any((c) => RegExp(
          r'(^|[^\p{L}])' + RegExp.escape(c.toLowerCase()) + r'([^\p{L}]|$)',
          unicode: true,
        ).hasMatch(lower));
  }

  group('${s.id}: registration and lookup wiring', () {
    test('it is a shipped, asset-backed pack with the right codes', () {
      expect(LanguagePack.all.map((p) => p.id), contains(s.id));
      expect(LanguagePack.byId(s.id), same(s.pack));
      expect(s.pack.shipped, isTrue);
      expect(s.pack.isDiscovered, isFalse);
      expect(s.pack.assetsDir, src);
      expect(s.pack.target, s.targetLower);
      expect(s.pack.native, 'en');
      expect(LanguagePair.supportedLanguages, containsAll(['en', s.targetLower]));
      expect(s.pack.translationLangPair, '${s.targetLower}|en');
    });

    test('lookup uses Google with no bundled dictionary', () {
      expect(s.pack.lookupBackend, LookupBackend.google);
      expect(Directory('$src/dictionaries').existsSync(), isFalse);
    });

    test('the TTS warmup probe exercises the TARGET language', () {
      expect(s.pack.warmupProbe, s.warmupProbe);
      if (s.hangul) {
        expect(ScriptCheck.profileOf(s.warmupProbe).hangul, greaterThan(0));
      }
      expect(s.warmupProbe, isNot(contains('Hello')));
    });
  });

  group('${s.id}: all thirteen files are real', () {
    test('every owned file plus the seed exists', () {
      for (final f in LanguagePack.files) {
        expect(File('$src/${f.name}').existsSync(), isTrue,
            reason: '${f.name} is missing from $s.id');
      }
      expect(File('$src/translation_seed.json').existsSync(), isTrue);
    });

    test('seeding from the bundle writes non-empty content', () async {
      final tmp = await Directory.systemTemp.createTemp('${s.id}_seed');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final sync = await PackStore(tmp.path).ensure(
        s.pack,
        levelSeed: null,
        seedFromBundle: (f) async => File('$src/$f').readAsString(),
      );
      expect(sync, isNotEmpty);
      for (final f in LanguagePack.files) {
        final seeded = File('${tmp.path}/${s.id}/${f.name}').readAsStringSync();
        expect(seeded.trim(), isNotEmpty, reason: '${f.name} seeded empty');
      }
    });

    test('levels are pair-specific, not the English-native root file', () {
      final own = read('levels.json');
      final root = File('assets/levels.json').readAsStringSync();
      expect(own, isNot(root));
      final levels = readJson('levels.json')['levels'] as List;
      expect(levels, hasLength(5));
      for (final l in levels) {
        final text = '${(l as Map)['text']}';
        expect(text, contains(s.targetName), reason: 'level ${l['level']}');
        expect(text, contains('English'),
            reason: 'English is the native fallback for ${s.id}');
      }
    });
  });

  group('${s.id}: every tool prompt follows the language rule', () {
    test('master teaches the target and names the English fallback', () {
      final m = read('master.md');
      // "Brazilian Portuguese" is the exact target name here; assert both
      // pieces rather than a phrase that a regional qualifier would break.
      expect(m, contains('learning'));
      expect(m, contains(s.targetName));
      expect(m, contains('chatting with them in'));
      expect(m, contains('fall back to English'));
      expect(m, contains('CRITICAL RULES'));
      expect(m, contains('{level}'));
      expect(m, contains('{personality}'));
      expect(m, contains('NEVER translate word for word'));
      expect(m, contains(s.correctWrong));
      expect(m, contains(s.correctRight));
    });

    test('translate goes target to native', () {
      final t = read('translate.md');
      expect(t, contains('${s.targetName} portion'));
      expect(t, contains('into English'));
      expect(t, contains('WRONG:'));
      expect(t, contains('RIGHT:'));
      expect(t, contains(s.translateTargetExample));
      expect(t, contains('Message: {msg}'));
    });

    test('correct explains mistakes in English and protects native-only text', () {
      final c = read('correct.md');
      expect(c, contains('proofreader'));
      expect(c, contains(s.targetName));
      expect(c, contains('English'));
      expect(c, contains('has_mistakes'));
      expect(c, contains('corrected_message'));
      expect(c, contains('explanations'));
      expect(c, contains('NEVER translate'));
      expect(c, contains(s.correctWrong));
      expect(c, contains(s.correctRight));
      expect(c, contains('Message: {msg}'));
    });

    test('suggest chips are target-language, with only target examples', () {
      final g = read('suggest.md');
      expect(g, contains('practise'));
      expect(g, contains(s.targetName));
      expect(g, contains('ALWAYS write your reply in'));
      expect(g, contains(s.targetName));
      expect(g, contains('BAD:'));
      expect(g, contains('GOOD:'));
      var good = 0;
      for (final line in g.split('\n')) {
        if (line.startsWith('GOOD:')) {
          good++;
          expect(hasTargetCue(line), isTrue,
              reason: 'GOOD chip must be the target language: $line');
        }
      }
      expect(good, greaterThanOrEqualTo(5));
    });

    test('explain is chunk-shaped, target-only, with the native sentinel', () {
      final e = read('explain.md');
      expect(e, contains('${s.targetName.toUpperCase()} parts'));
      expect(e, contains('in English'));
      expect(e, contains('One line per chunk'));
      expect(e.toLowerCase(), contains('no summary, no skeleton, no commentary'));
      expect(e, contains('NEVER translate the whole message'));
      expect(e, contains(s.explainChunk));
      expect(e, contains('(none)'));
      expect(e, contains('Message: {msg}'));
      expect(e, isNot(contains('Key points:')));
    });

    test('hidden roleplay tools stay English but name the target', () {
      final rp = readJson('roleplay.json');
      final tp = readJson('tool-prompts.json');
      expect(rp['initiator'],
          contains('roleplay in ${s.targetName.toLowerCase()}'));
      expect(rp['initiator'], contains('{setting}'));
      expect(rp['initiator'], contains('{llm_role}'));
      for (final p in ['approval', 'create_setting']) {
        expect(tp[p], contains('learning'));
        expect(tp[p], contains(s.targetName));
        expect(tp[p], isNot(contains('«')));
      }
      expect(tp['create_setting'], contains('write all 4 values in ENGLISH'));
    });
  });

  group('${s.id}: user-facing data', () {
    test('roleplay intro and approval chips are English', () {
      final rp = readJson('roleplay.json');
      expect(rp['intro'], contains("Let's role-play"));
      expect(rp['intro'], contains('{setting}'));
      expect(rp['intro'], contains('{llm_role}'));
      expect((rp['approve_replies'] as List), hasLength(1));
      for (final reply in rp['approve_replies'] as List) {
        expect('$reply', contains('Yes'));
        expect(hasTargetCue('$reply'), isFalse);
      }
    });

    test('topics ask in English and teach the target in EVERY row', () {
      final topics = readJsonl('topics.jsonl');
      expect(topics.length, greaterThanOrEqualTo(30));
      for (final t in topics) {
        expect(t['topic'], isA<String>());
        expect(t['question'], isA<String>());
        expect(t['target'], isA<String>());
        expect(t['question'], isNot(t['target']));
        // A third language cannot hide in a question that should be English.
        expect(hasTargetCue('${t['question']}'), isFalse,
            reason: 'question must be English: ${t['question']}');
        expect(hasTargetCue('${t['target']}'), isTrue,
            reason: 'target must be ${s.targetName}: ${t['target']}');
        if (s.hangul) {
          expect(ScriptCheck.profileOf('${t['target']}').hangul, greaterThan(0));
        }
      }
      expect(topics.first['question'], s.firstTopicQuestion);
      expect(topics.first['target'], s.firstTopicTarget);
    });

    test('scenarios are English in EVERY field', () {
      final scenarios = readJsonl('scenarios.jsonl');
      expect(scenarios.length, greaterThanOrEqualTo(40));
      for (final sc in scenarios) {
        for (final k in [
          'setting',
          'llm_role',
          'user_role',
          'setting_description',
        ]) {
          expect(sc[k], isA<String>(), reason: '$k missing');
          expect(hasTargetCue('${sc[k]}'), isFalse,
              reason: 'scenario values are quoted into the English intro: '
                  '$k = ${sc[k]}');
        }
      }
    });

    test('user voice: free is English, roleplay is the target in EVERY line', () {
      final v = readJson('user-voice.json');
      final free = v['free'] as List;
      final roleplay = v['roleplay'] as List;
      expect(free.length, greaterThanOrEqualTo(3));
      expect(roleplay.length, greaterThanOrEqualTo(4));
      for (final line in free) {
        expect(hasTargetCue('$line'), isFalse, reason: 'free: $line');
      }
      for (final line in roleplay) {
        expect(hasTargetCue('$line'), isTrue, reason: 'roleplay: $line');
      }
    });

    test('approval routing works and the two lists never collide', () {
      final c = readJson('checks.json');
      final approval = (c['approval_words'] as List).cast<String>();
      final suggestions = (c['suggestion_phrases'] as List).cast<String>();
      expect(approval, containsAll(['yes', 'ok', ...s.approvalTargetWords]));
      expect(suggestions,
          containsAll(<String>[...s.suggestionTargetPhrases]));
      for (final a in approval) {
        for (final g in suggestions) {
          expect(g.toLowerCase().contains(a.toLowerCase()), isFalse,
              reason: 'suggestion "$g" contains approval "$a"');
        }
      }
      expect((c['hallucinations'] as List), isNotEmpty);
      expect(c['romaji'], isEmpty);
    });

    test('curated seeds are target keys with English glosses', () {
      final words =
          (readJson('translation_seed.json')['words'] as Map).cast<String, dynamic>();
      for (final w in s.seedWords) {
        expect(words.containsKey(w), isTrue, reason: 'seed missing $w');
        final translations = (words[w]['translations'] as List).cast<String>();
        expect(translations, isNotEmpty);
        expect(translations.first, isNotEmpty);
      }
    });
  });

  group('${s.id}: no third language, and the app-side gates', () {
    final allText = <String>[
      for (final f in [
        ...LanguagePack.files.map((e) => e.name),
        'translation_seed.json',
      ])
        read(f),
    ].join('\n');

    test('no foreign language token appears anywhere in the pack', () {
      for (final token in s.foreignTokens) {
        expect(allText.toLowerCase(), isNot(contains(token.toLowerCase())),
            reason: 'third-language token "$token" leaked into ${s.id}');
      }
    });

    test('the correction gate distinguishes English from the target', () {
      expect(
        hasTargetLanguageText(
          text: 'I went to the shop yesterday and it was closed.',
          target: s.targetLower,
          native: 'en',
        ),
        isFalse,
        reason: 'an English-only message must not reach the proofreader',
      );
      expect(
        hasTargetLanguageText(
          text: s.firstTopicTarget,
          target: s.targetLower,
          native: 'en',
        ),
        isTrue,
        reason: 'the target sentence must reach the proofreader',
      );
      expect(
        hasTargetLanguageText(
          text: 'I said ${s.firstTopicTarget} today',
          target: s.targetLower,
          native: 'en',
        ),
        isTrue,
        reason: 'a mixed message must reach the proofreader',
      );
    });

    test('hidden roleplay text is never proofread', () {
      expect(
        shouldCorrectUserTurn(
          hidden: true,
          sent: s.firstTopicTarget,
          shown: 'Yes, let\'s do it!',
        ),
        isFalse,
      );
      expect(
        shouldCorrectUserTurn(
          hidden: false,
          sent: s.firstTopicTarget,
          shown: s.firstTopicTarget,
        ),
        isTrue,
      );
    });
  });
}
