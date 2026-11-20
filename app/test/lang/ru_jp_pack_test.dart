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

    test('scenario values are Russian and quoted into the intro', () {
      final first = jsonDecode(
        File('$_src/scenarios.jsonl').readAsStringSync().split('\n').first,
      ) as Map<String, dynamic>;
      for (final key in [
        'setting',
        'llm_role',
        'user_role',
        'setting_description',
      ]) {
        expect(first[key], contains(cyrillic), reason: key);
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
      }
    });

    test('user voice: free is Russian, roleplay is Japanese', () {
      final v = jsonDecode(read('user-voice.json')) as Map<String, dynamic>;
      expect((v['free'] as List).first, contains(cyrillic));
      expect((v['roleplay'] as List).first, contains(japanese));
    });

    test('checks carry Russian approval words and Japanese romaji', () {
      final c = jsonDecode(read('checks.json')) as Map<String, dynamic>;
      expect(
        (c['approval_words'] as List).any((w) => cyrillic.hasMatch('$w')),
        isTrue,
      );
      expect(c['romaji'], contains('konnichiwa'));
    });

    test('the target gate recognizes kana and kanji', () {
      expect(ScriptCheck.profileOf('こんにちは').hasJapanese, isTrue);
      expect(LanguagePair.scriptFamily[LanguagePack.ruJp.target], 'cjk');
    });
  });
}
