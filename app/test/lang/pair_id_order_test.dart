// The id order: `<native>-<target>` — what the learner speaks, then what they learn.
//
// Found by a user creating a pair: "I speak English, I want to learn Russian"
// reported that `ru-en` had been created, and nothing was. `ru-en` is a pack for
// the OPPOSITE direction — a Russian speaker learning English — so the request
// collided with an existing shipped pack, every file it wanted to write was already
// there, and the success message was unconditional.
//
// Three places built the id and all three had it backwards, which is why tests
// asserting the old order passed for as long as they did:
//
//   * `LanguagePair.id`          -> was '$target-$native'
//   * `LanguagePack.discovered`  -> was '$target-$native'
//   * `PairRegistry._parseId`    -> returned (first, second) as (target, native)
//
// The last one is the worse half: it is how a pack is READ, so every custom pair
// in existence was loaded with its two languages swapped, not merely filed under
// the wrong folder name.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  late Directory tmp;
  late PairRegistry reg;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_pairid');
    reg = PairRegistry(tmp.path);
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('the convention', () {
    test('a pair id is native first, then target', () {
      // A speaker of English learning Russian is 'en-ru'.
      expect(const LanguagePair(target: 'ru', native_: 'en').id, 'en-ru');
      expect(const LanguagePair(target: 'ja', native_: 'en').id, 'en-ja');
    });

    test('the shipped packs follow it', () {
      expect(LanguagePack.engJp.id, 'eng-jp');
      expect(LanguagePack.engJp.native, 'en');
      expect(LanguagePack.engJp.target, 'ja');
      expect(LanguagePack.ruEn.id, 'ru-en');
      expect(LanguagePack.ruEn.native, 'ru');
      expect(LanguagePack.ruEn.target, 'en');
    });

    test('every id-producing path agrees', () {
      // The const pack constructors cannot call LanguagePair.idFor, so this is
      // what keeps them honest.
      for (final native in ['en', 'ru', 'ja', 'fr']) {
        for (final target in ['ru', 'ja', 'en', 'fr']) {
          if (native == target) continue;
          final id = LanguagePair.idFor(native: native, target: target);
          expect(LanguagePack.discovered(target: target, native: native).id, id,
              reason: 'native=$native target=$target');
          expect(LanguagePair(target: target, native_: native).id, id,
              reason: 'native=$native target=$target');
        }
      }
    });

    test('the mirror of a shipped pair is a different id', () {
      // 'ja-en' is NOT a spelling of eng-jp. It is a Japanese speaker learning
      // English — a different user with a different pack — and treating the two as
      // the same was the quiet half of the bug.
      expect(LanguagePair.idFor(native: 'ja', target: 'en'), 'ja-en');
      expect(LanguagePair.idFor(native: 'en', target: 'ja'), 'en-ja');
      expect(PairRegistry.resolve('ja-en').shipped, isFalse);
      expect(PairRegistry.resolve('en-ja').id, 'eng-jp',
          reason: 'en-ja is eng-jp\'s own languages, so it resolves to it');
    });

    test('parseId round-trips', () {
      for (final w in ['en-ru', 'ru-fr', 'ja-en']) {
        final parts = LanguagePair.parseId(w);
        expect(parts, isNotNull, reason: w);
        expect(LanguagePair.idFor(
            native: parts!.native, target: parts.target), w, reason: w);
      }
      expect(LanguagePair.parseId('nonsense'), isNull);
      expect(LanguagePair.parseId('ru-ru'), isNull,
          reason: 'nothing to learn from yourself');
    });
  });

  group('the case that was reported', () {
    test('"I speak English, I want Russian" creates en-ru, not ru-en', () async {
      final result = await reg.createCustom(target: 'ru', native: 'en');

      expect(result.outcome, CustomPairOutcome.created);
      expect(result.pack!.id, 'en-ru');
      expect(Directory('${tmp.path}/en-ru').existsSync(), isTrue,
          reason: 'the folder is named by the id');

      // The critical part: it must NOT have touched the shipped pair's folder.
      expect(Directory('${tmp.path}/ru-en').existsSync(), isFalse,
          reason: 'ru-en is a different pair and must be left alone');

      // And the new folder really is the two languages asked for.
      final found = (await reg.discover())
          .firstWhere((a) => a.id == 'en-ru');
      expect(found.pack.target, 'ru');
      expect(found.pack.native, 'en');
      expect(found.pack.title, 'English → Russian');
    });

    test('a pair that already ships is refused, not silently reused', () async {
      // Asking for Russian-native/English-target is the shipped ru-en. Creating a
      // folder there would shadow a complete shipped pack with empty placeholders.
      final result = await reg.createCustom(target: 'en', native: 'ru');
      expect(result.outcome, CustomPairOutcome.alreadyShipped);
      expect(result.pack!.id, 'ru-en');
      expect(result.message, contains('already ships'));
      expect(Directory('${tmp.path}/ru-en').existsSync(), isFalse,
          reason: 'nothing is written over a shipped pair');
    });

    test('a discovered folder is reopened, and never reset', () async {
      await reg.createCustom(target: 'ru', native: 'fr');
      final master = File('${tmp.path}/fr-ru/master.md');
      await master.writeAsString('MY OWN PROMPT');
      final again = await reg.createCustom(target: 'ru', native: 'fr');
      expect(again.outcome, CustomPairOutcome.alreadyExisted);
      expect(master.readAsStringSync(), 'MY OWN PROMPT',
          reason: 'a button a user may press twice must not cost their work');
    });

    test('an impossible pair is refused with a reason', () async {
      for (final (target, native) in const [('klingon', 'en'), ('ru', 'ru')]) {
        final r = await reg.createCustom(target: target, native: native);
        expect(r.outcome, CustomPairOutcome.invalid, reason: '$target-$native');
        expect(r.pack, isNull);
        expect(r.message, isNotEmpty);
      }
    });

    test('discovery reads the folder in the same order it was written', () async {
      await reg.createCustom(target: 'ru', native: 'fr');
      final a = (await reg.discover()).firstWhere((x) => x.id == 'fr-ru');
      // A pack is READ from this folder, so getting the order wrong here swapped
      // the two languages of every custom pair — not just its name.
      expect(a.pack.native, 'fr');
      expect(a.pack.target, 'ru');
      expect(a.dir, endsWith('fr-ru'));
    });
  });
}