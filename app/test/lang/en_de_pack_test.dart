// The third shipped pair: English native, learning German.
//
// Both languages use the Latin script, so unlike ru-en the script gate cannot
// tell them apart — the pack's own prompts carry the language distinction. This
// test pins the parts that are easy to get silently backwards: the direction of
// translate.md, the language of the roleplay fields, and the dictionary's
// headword/gloss direction (German headwords, English glosses).
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

const _src = 'assets/packs/en-de';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('en_de_pack');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  String read(String f) => File('$_src/$f').readAsStringSync();

  group('registration and identity', () {
    test('it is registered as a shipped, asset-backed pack', () {
      expect(LanguagePack.all.map((p) => p.id), contains('en-de'));
      expect(LanguagePack.byId('en-de'), same(LanguagePack.enDe));
      expect(LanguagePack.enDe.shipped, isTrue);
      expect(LanguagePack.enDe.isDiscovered, isFalse);
      expect(LanguagePack.enDe.assetsDir, _src);
    });

    test('the codes are the right way round', () {
      expect(LanguagePack.enDe.target, 'de');
      expect(LanguagePack.enDe.native, 'en');
      expect(LanguagePair.supportedLanguages, containsAll(['en', 'de']));
    });

    test('the warmup probes the TARGET language', () {
      expect(LanguagePack.enDe.warmupProbe, 'Guten Tag.');
      expect(LanguagePack.enDe.warmupProbe, contains('Guten Tag'));
      expect(LanguagePack.enDe.warmupProbe, isNot(contains('Hello')));
    });
  });

  group('all eleven content files are present', () {
    test('every file the pack owns exists on disk', () {
      for (final f in LanguagePack.files) {
        expect(
          File('$_src/${f.name}').existsSync(),
          isTrue,
          reason: '${f.name} is missing from the shipped pack',
        );
      }
    });

    test(
      'seeding from the bundle writes real content, not placeholders',
      () async {
        final sync = await PackStore(tmp.path).ensure(
          LanguagePack.enDe,
          levelSeed: null,
          seedFromBundle: (f) async => File('$_src/$f').readAsString(),
        );
        expect(sync, isNotEmpty);
        for (final f in LanguagePack.files) {
          final seeded = File('${tmp.path}/en-de/${f.name}').readAsStringSync();
          expect(seeded, isNotEmpty, reason: '${f.name} seeded empty');
        }
      },
    );
  });

  group('language roles follow the rule', () {
    test('instructions are English but name German as the target', () {
      final master = read('master.md');
      expect(master, contains('learning German'));
      expect(master, contains('chatting with them in German'));
      expect(master, contains('fall back to English'));
      // The instruction itself is English, not a translation of the pair.
      expect(master, contains('CRITICAL RULES'));
    });

    test('translate goes target to native: German into English', () {
      final t = read('translate.md');
      expect(t, contains('German portion'));
      expect(t, contains('into English'));
    });

    test(
      'roleplay initiator instructs German, intro and approval are English',
      () {
        final rp = jsonDecode(read('roleplay.json')) as Map<String, dynamic>;
        expect(rp['initiator'], contains('roleplay in german'));
        expect(rp['intro'], contains("Let's role-play"));
        expect((rp['approve_replies'] as List).first, isA<String>());
        expect(rp['approve_replies'].toString(), contains('Yes'));
      },
    );

    test('checks carry approval words in both languages', () {
      final c = jsonDecode(read('checks.json')) as Map<String, dynamic>;
      final approval = (c['approval_words'] as List).cast<String>();
      expect(approval, contains('yes'));
      expect(approval, contains('ja'));
      expect(approval, contains('gerne'));
      expect((c['suggestion_phrases'] as List), isNotEmpty);
    });

    test('topics ask in English and teach German; scenarios are English', () {
      final topics = read('topics.jsonl')
          .trim()
          .split('\n')
          .map(jsonDecode)
          .toList();
      expect(topics, isNotEmpty);
      for (final t in topics) {
        expect(t['question'], isA<String>());
        expect(t['target'], isA<String>());
        expect(t['question'], isNot(t['target']));
      }
      expect(topics.first['question'], 'What movies do you like?');
      expect(topics.first['target'], 'Welche Filme magst du?');
      final scenarios = read('scenarios.jsonl')
          .trim()
          .split('\n')
          .map(jsonDecode)
          .toList();
      expect(scenarios, isNotEmpty);
      for (final s in scenarios) {
        for (final key in [
          'setting',
          'llm_role',
          'user_role',
          'setting_description',
        ]) {
          expect(s[key], isA<String>(), reason: '$key missing in a scenario');
        }
      }
    });
  });

  group('dictionary direction', () {
    test('the bundled zip has German headwords and English glosses', () {
      final path = '$_src/dictionaries/wty-de-en.zip';
      expect(File(path).existsSync(), isTrue);
      final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
      final index = archive.findFile('index.json');
      expect(index, isNotNull);
      final meta = jsonDecode(utf8.decode(index!.content as List<int>)) as Map;
      expect(meta['format'], 3);
      expect(meta['sourceLanguage'], 'de');
      expect(meta['targetLanguage'], 'en');
      expect(
        archive.files
            .map((f) => f.name)
            .where((n) => RegExp(r'^term_bank_\d+\.json$').hasMatch(n)),
        isNotEmpty,
      );
    });
  });
}
