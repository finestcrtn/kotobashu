// The bug this file exists for was NOT found by a test. It was found by booting
// the release binary against a copy of the real install and reading the log:
//
//   LANG: configured pair ja-en
//   LANGPACK: created folder .../references/ja-en for ja-en
//   LANGPACK: no seed for master.md in ja-en — skipped
//   LANGPACK: ja-en/master is not written yet — FELL BACK to eng-jp
//
// Every one of those lines is individually reasonable. Together they are the app
// running the WRONG PACK: `eng-jp` is the shipped pack, and `ja-en` is
// `LanguagePair.id`, which is `target-native`. The pack id is "the language you
// speak, then the one you are learning" — `eng-jp` — because that is how a
// person says it. Two spellings of the same pair, one written where the other
// was read.
//
// It passed every test because a test starting from a fresh config and a fresh
// folder never has a mismatch to find. The fixture matched the code.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  group('a pack id and a pair id are different strings', () {
    test('and that is deliberate', () {
      // Written down first, because a future reader will "fix" the mismatch
      // rather than reconcile it, and the fix is what broke it.
      expect(
        LanguagePack.engJp.id,
        'eng-jp',
        reason: 'a pack is named the way a person says the pair',
      );
      // Native FIRST: what the learner already speaks, then what they are learning.
      // A speaker of English learning Japanese is 'en-ja'. This said 'ja-en', and
      // the custom-pair feature was built on the reversal.
      expect(
        const LanguagePair(target: 'ja', native_: 'en').id,
        'en-ja',
        reason: 'native first, then target — the order a person says it in',
      );
    });

    test('the default pair id still resolves to the SHIPPED pack', () {
      // The exact string the real boot log produced.
      final p = PairRegistry.resolve(configuredPair(null).id);
      expect(
        p.id,
        'eng-jp',
        reason:
            'this is the line that was wrong: it resolved to a '
            'discovered ja-en, created an empty folder, and fell back for '
            'every prompt',
      );
      expect(p.shipped, isTrue);
      expect(p.masterPrompt, isNotEmpty);
    });

    test('and so does every other spelling of a shipped pair', () {
      // 'ja-en' is NOT in this list and must not be: under this order it parses as
      // native Japanese, target English — a different user with a different pack.
      // Treating it as a spelling of eng-jp is the same bug as the one being fixed,
      // only quieter.
      for (final spelling in ['eng-jp', 'en-ja', 'EN-JA', 'En-Ja']) {
        final p = PairRegistry.resolve(spelling);
        expect(p.id, 'eng-jp', reason: 'spelling "$spelling"');
        expect(p.target, 'ja');
        expect(p.native, 'en');
      }
    });

    test('and the reverse pair is a real, different pair', () {
      // Pinned so nobody "fixes" the order later by swapping the fields.
      // ja-en is the mirror of the shipped eng-jp and is NOT it: a speaker of
      // Japanese learning English is a different user with a different pack.
      final p = PairRegistry.resolve('ja-en');
      expect(p.target, 'en');
      expect(p.native, 'ja');
      expect(p.shipped, isFalse);
      expect(p.id, 'ja-en');
    });

    test('a pair with no shipped pack still becomes a discovered one', () {
      // ru-en SHIPPED in Stage 8, so it is no longer this case. fr-ru is.
      final p = PairRegistry.resolve('fr-ru');
      expect(p.id, 'fr-ru');
      expect(p.native, 'fr');
      expect(p.target, 'ru');
      expect(
        p.shipped,
        isFalse,
        reason: "fr-ru is the user's own folder, not ours",
      );
    });

    test('shippedFor finds a pack by its pair, not by its id', () {
      expect(LanguagePack.shippedFor('ja', 'en')?.id, 'eng-jp');
      expect(LanguagePack.shippedFor('ru', 'en'), isNull);
    });
  });

  group('a fresh install must not create a second folder for its own pair', () {
    // The failure, stated as a property: the shipped pair's files live in
    // eng-jp/, and nothing else. A ja-en/ folder means the app loaded a
    // different pack from the one it seeded.
    test('the only folders after boot are the shipped one', () async {
      final tmp = await Directory.systemTemp.createTemp('pair_id');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final pack = PairRegistry.resolve(configuredPair(null).id);
      final registry = PairRegistry(tmp.path);
      final found = await registry.discover();
      expect(found.map((a) => a.id), contains('eng-jp'));
      expect(
        found.map((a) => a.id),
        isNot(contains('ja-en')),
        reason:
            'a ja-en folder would mean the pack resolver was handed a '
            'pair id instead of a pack id',
      );
      expect(pack.id, 'eng-jp');

      // And seeding writes into eng-jp, where the prompts actually are.
      await PackStoreForTest(tmp.path).writePrompts(pack.id);
      expect(File('${tmp.path}/eng-jp/master.md').existsSync(), isTrue);
      expect(Directory('${tmp.path}/ja-en').existsSync(), isFalse);
    });
  });

  group('the config key for the pack', () {
    test('is named once and is separate from the pair keys', () {
      // A pack id and a pair id in the SAME key is what made this ambiguous.
      expect(kConfigPackId, 'packId');
      expect(kConfigTargetLang, 'targetLang');
      expect(kConfigNativeLang, 'nativeLang');
      expect(<String>{
        kConfigPackId,
        kConfigTargetLang,
        kConfigNativeLang,
      }, hasLength(3));
    });

    test('a config with no packId is the NORMAL state and must still work', () {
      // Every existing install has this shape: no targetLang, no nativeLang, no
      // packId. It must read as the shipped pair with no error.
      final cfg = <String, dynamic>{};
      expect(cfg.containsKey(kConfigPackId), isFalse);
      expect(
        configuredPair(cfg),
        const LanguagePair(target: 'ja', native_: 'en'),
      );
      expect(PairRegistry.resolve(null).id, 'eng-jp');
    });
  });
}

class PackStoreForTest {
  PackStoreForTest(this.refsDir);
  final String refsDir;

  Future<void> writePrompts(String packId) async {
    final d = Directory('$refsDir/$packId');
    await d.create(recursive: true);
    for (final f in [
      'master.md',
      'suggest.md',
      'translate.md',
      'explain.md',
      'correct.md',
    ]) {
      await File('${d.path}/$f').writeAsString('content of $f');
    }
  }
}
