// The fourth shipped pair: Russian native, Japanese target. It combines the
// Russian-facing user text of ru-en with the Japanese target rules of eng-jp,
// and is the pair that exercises API lookup with a lexicon-derived word boundary.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/lookup_backend.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

const _src = 'assets/packs/ru-jp';

void main() {
  late Directory tmp;
  late List<SyncResult> sync;
  late PackContent content;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ru_jp');
    sync = await PackStore(tmp.path).ensure(
      LanguagePack.ruJp,
      levelSeed: null,
      seedFromBundle: (f) async => File('$_src/$f').readAsString(),
    );
    content = PackContent(PackStore(tmp.path), LanguagePack.ruJp);
    await content.load();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  String read(String f) => File('$_src/$f').readAsStringSync();
  final cyrillic = RegExp(r'[А-Яа-яЁё]');
  final japanese = RegExp(r'[\u3040-\u30ff\u4e00-\u9fff]');

  group('registration and backend', () {
    test('it is the fourth shipped pair', () {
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
      expect(LanguagePack.byId('ru-jp'), same(LanguagePack.ruJp));
      expect(LanguagePack.ruJp.shipped, isTrue);
      expect(LanguagePack.ruJp.isDiscovered, isFalse);
      expect(LanguagePack.ruJp.assetsDir, _src);
    });

    test('native and target are the right way round', () {
      expect(LanguagePack.ruJp.native, 'ru');
      expect(LanguagePack.ruJp.target, 'ja');
      expect(LanguagePack.ruJp.translationLangPair, 'ja|ru');
      expect(LanguagePack.ruJp.lookupBackend, LookupBackend.google);
    });

    test('the warmup exercises the target script', () {
      expect(LanguagePack.ruJp.warmupProbe, 'こんにちは。');
      expect(content.warmupProbe(), contains(japanese));
      expect(content.warmupProbe(), isNot(contains(cyrillic)));
    });
  });

  group('all files seed from the bundle', () {
    test('every file is created and non-empty', () {
      expect(sync, hasLength(LanguagePack.fileOrder.length));
      for (final r in sync) {
        expect(r.outcome, SyncOutcome.created, reason: r.file);
      }
      for (final f in LanguagePack.files) {
        final file = File('${tmp.path}/ru-jp/${f.name}');
        expect(file.existsSync(), isTrue, reason: f.name);
        expect(file.readAsStringSync().trim(), isNotEmpty, reason: f.name);
      }
    });

    test('the pack supplies no Dart seed', () {
      for (final f in LanguagePack.fileOrder) {
        expect(LanguagePack.ruJp.seedFor(f), isNull, reason: f);
      }
    });
  });

  group('curated grammar seeds', () {
    test('common Japanese particles have Russian explanations', () {
      final seeds =
          jsonDecode(read('translation_seed.json')) as Map<String, dynamic>;
      final words = seeds['words'] as Map<String, dynamic>;
      for (final particle in ['は', 'が', 'を', 'に', 'で', 'と', 'です']) {
        expect(words.containsKey(particle), isTrue, reason: particle);
        expect(words[particle]['translations'], isNotEmpty);
        expect(words[particle]['translations'].first, contains(cyrillic));
      }
    });
  });

  group('language roles follow who reads what', () {
    test('instructions are in English, direction target to native', () {
      final master = read('master.md');
      expect(master, contains('learning Japanese'));
      expect(master, contains('Russian'));
      expect(read('translate.md'), contains('Japanese portion'));
      expect(read('translate.md'), contains('into Russian'));
    });

    test('the explain prompt is in Russian with Japanese chunks', () {
      final e = read('explain.md');
      expect(e, contains('JAPANESE parts'));
      expect(e, contains('Reply in Russian only'));
      expect(e, contains('今日は'));
      expect(e, contains('(none)'));
    });

    test('the user-facing roleplay text is Russian, the initiator English', () {
      final rp = jsonDecode(read('roleplay.json')) as Map<String, dynamic>;
      expect(rp['intro'], contains(cyrillic));
      expect(rp['approve_replies'].first, contains(cyrillic));
      expect(rp['initiator'], contains('roleplay in japanese'));
      expect(rp['initiator'], isNot(contains(cyrillic)));
    });

    test('EVERY scenario is Russian and names no third language', () {
      final lines = File('$_src/scenarios.jsonl')
          .readAsStringSync()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      for (final line in lines) {
        final s = jsonDecode(line) as Map<String, dynamic>;
        for (final key in [
          'setting',
          'llm_role',
          'user_role',
          'setting_description',
        ]) {
          expect(s[key], contains(cyrillic), reason: '$key in $line');
          expect('$s[key]', isNot(contains('английск')), reason: line);
        }
      }
    });

    test('topics ask in Russian and teach Japanese', () {
      final lines = File('$_src/topics.jsonl')
          .readAsStringSync()
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      expect(lines.length, greaterThan(40));
      for (final line in lines) {
        final t = jsonDecode(line) as Map<String, dynamic>;
        expect(t['question'], contains(cyrillic));
        expect(t['target'], contains(japanese));
        expect('${t['question']}', isNot(contains('английск')), reason: line);
      }
    });

    test('EVERY user-voice line is Russian free speech or Japanese practice',
        () {
      final v = jsonDecode(read('user-voice.json')) as Map<String, dynamic>;
      for (final line in v['free'] as List) {
        expect('$line', contains(cyrillic), reason: 'free: $line');
        expect('$line', isNot(contains('английск')));
      }
      for (final line in v['roleplay'] as List) {
        expect('$line', contains(japanese), reason: 'roleplay: $line');
      }
    });

    test('approval words are Russian only; romaji stays for STT', () {
      final c = jsonDecode(read('checks.json')) as Map<String, dynamic>;
      const english = {
        'yes', 'yeah', 'yep', 'ok', 'okay', 'sure', 'go', 'start', 'begin',
        'approve', 'perfect', 'done',
      };
      for (final w in c['approval_words'] as List) {
        expect(english.contains('$w'.toLowerCase()), isFalse, reason: '$w');
      }
      expect(c['romaji'], contains('konnichiwa'));
    });

    test('the target gate recognizes kana and kanji', () {
      expect(ScriptCheck.profileOf('こんにちは').hasJapanese, isTrue);
      expect(LanguagePair.scriptFamily[LanguagePack.ruJp.target], 'cjk');
    });
  });

  // Regression group for the bug where ru-jp inherited English-native prompts
  // from eng-jp/ru-en. English is instruction prose ONLY for this pair; any
  // English that looks like speech, an example, a chip or a level rule is wrong.
  group('NO THIRD LANGUAGE — English never appears as speech', () {
    const englishSpeech = [
      'Can you say that slower?',
      'What does that mean?',
      'I watched it yesterday',
      'Yeah,',
      'kinda',
      'wanna know more?',
      'I\'m doing well',
      'Do you like cola?',
      'What did you do last weekend?',
      'Can I see the menu?',
      'yeah', 'nah', 'idk', 'anyway',
      'Latin letters ONLY',
      'yesterday vchera',
    ];

    test('the bundled level seed is pair-specific, not the eng-jp file', () {
      final own = read('levels.json');
      final engJp = File('assets/levels.json').readAsStringSync();
      expect(own, isNot(engJp),
          reason: 'copying the English-native levels would make the model '
              'speak English despite the pair being Russian-native');
      expect(PackMeta.hashOf(own), isNot(PackMeta.hashOf(engJp)));
    });

    test('level rules name Russian as the fallback, never English', () {
      final levels = jsonDecode(read('levels.json')) as Map<String, dynamic>;
      for (final level in levels['levels'] as List) {
        final text = '${level['text']}';
        expect(text, contains('RUSSIAN'), reason: '${level['level']}');
        expect(text, isNot(contains('speak mostly in English')));
        expect(text, isNot(contains('fall back to English')));
        expect(text, isNot(contains('plain English')));
        expect(text, isNot(contains('drop to English')));
        expect('${level['summary']}', isNot(contains('English')));
      }
    });

    test('master prompt has no English example replies', () {
      final master = read('master.md');
      for (final phrase in englishSpeech) {
        expect(master, isNot(contains(phrase)), reason: phrase);
      }
      expect(master, contains('EXAMPLES (every example is Russian and/or Japanese'));
    });

    test('suggest prompt produces Japanese chips, not English replies', () {
      final s = read('suggest.md');
      for (final phrase in englishSpeech) {
        expect(s, isNot(contains(phrase)), reason: phrase);
      }
      expect(s, contains('Every chip must be JAPANESE'));
      expect(s, contains('メニューを見せてください'));
      for (final line in s.split('\n')) {
        if (line.startsWith('GOOD:') || line.startsWith('Friend:')) {
          expect(line, anyOf(contains(cyrillic), contains(japanese)),
              reason: line);
        }
      }
    });

    test('correction and seed POS notes contain no English calques', () {
      expect(read('correct.md'), isNot(contains('interested in')));
      final seeds =
          jsonDecode(read('translation_seed.json')) as Map<String, dynamic>;
      for (final entry in (seeds['words'] as Map).values) {
        final pos = '${entry['pos'] ?? ''}';
        if (pos.isEmpty) continue;
        expect(pos, contains(cyrillic), reason: 'POS tag $pos must be Russian');
      }
    });

    test('tool prompts and roleplay approval data refuse English tokens', () {
      final tools = jsonDecode(read('tool-prompts.json')) as Map<String, dynamic>;
      for (final token in ['"yes"', '"ok"', '"go"', '"let\'s do it"']) {
        expect(tools['approval'], isNot(contains(token)), reason: token);
      }
      final rp = jsonDecode(read('roleplay.json')) as Map<String, dynamic>;
      for (final reply in rp['approve_replies'] as List) {
        expect('$reply', contains(cyrillic));
      }
    });
  });
}
