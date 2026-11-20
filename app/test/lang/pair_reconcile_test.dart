// The config the pair-switch bug left on disk, which is what the user's own
// installation still contained when this was found:
//
//     {"packId": "eng-jp", "targetLang": "en", "nativeLang": "ru"}
//
// A Russian pair with an English-Japanese pack. The pack decides which prompts
// load and the pair decides what STT listens for, so that config runs Japanese
// prompts under a Russian speech recogniser, and every individual component
// behaves exactly as written.
//
// Nothing in the app noticed, because each half was correct on its own. The
// mismatch is only visible when the two are compared, which is what this file
// does.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  const enRu = LanguagePair(target: 'en', native_: 'ru');
  const jaEn = LanguagePair(target: 'ja', native_: 'en');

  group('a pack id and a pair that agree are left alone', () {
    test('eng-jp with ja-en', () {
      expect(resolveConfigPackId(configuredId: 'eng-jp', pair: jaEn), 'eng-jp');
    });

    test('ru-en with en-ru', () {
      expect(resolveConfigPackId(configuredId: 'ru-en', pair: enRu), 'ru-en');
    });

    test('a pre-Phase-21 config with no id at all', () {
      // The overwhelmingly common case, and the one that must keep working
      // untouched: absent means "use the default", not "reconcile".
      expect(resolveConfigPackId(configuredId: null, pair: jaEn), isNull);
      expect(resolveConfigPackId(configuredId: '', pair: jaEn), isEmpty);
    });
  });

  group('a pack id and a pair that disagree are reconciled', () {
    test('the pair wins, because it is what the user selected', () {
      // The state on disk: the pair says ru-en, the id still says eng-jp.
      // Trusting the id would undo the user's switch silently, which is the
      // original bug with the sign flipped.
      expect(resolveConfigPackId(configuredId: 'eng-jp', pair: enRu), 'ru-en');
    });

    test('and the reverse', () {
      expect(resolveConfigPackId(configuredId: 'ru-en', pair: jaEn), 'eng-jp');
    });

    test('a conflated PAIR id is still accepted, not treated as a mismatch',
        () async {
      // `en-ja` is what `LanguagePair.id` builds, while the pack is `eng-jp`.
      // `PairRegistry.resolve` already maps one onto the other, so the two
      // resolve to the same pack and must be left as they are. If this ever
      // started reconciling, every config written before the key existed would
      // be rewritten on every launch.
      expect(resolveConfigPackId(configuredId: 'en-ja', pair: jaEn), 'en-ja');
    });

    test('a pair with no shipped pack yields no id, not the default one', () {
      // Returning `LanguagePack.fallback.id` here would serve Japanese prompts
      // to a Dutch learner: the exact class of bug this layer exists to stop.
      // Null means "load no pack", which the UI can show and the user can fix.
      // Use Dutch, not French/Spanish/Italian/Portuguese: those are shipped now.
      expect(
        resolveConfigPackId(
          configuredId: 'eng-jp',
          pair: const LanguagePair(target: 'nl', native_: 'en'),
        ),
        isNull,
      );
    });

    test('an absent custom pack is not replaced by a shipped one', () {
      // `resolve` turns an unknown-but-well-formed id into a DISCOVERED pack for
      // that pair, so it agrees with the pair and is returned unchanged. The
      // user's pack stays missing rather than being swapped for a shipped pack
      // that merely has the right language codes.
      expect(
        resolveConfigPackId(
          configuredId: 'ja-en-my-pack',
          pair: jaEn,
        ),
        'ja-en-my-pack',
      );
    });
  });

  group('the reconciled state is what the next launch would load', () {
    test('so the whole app agrees on one pair', () {
      // The property that was missing: prompts, STT and TTS all reading the same
      // pair. Before this, the pack and the pair could each be right about
      // themselves and wrong about each other.
      final id = resolveConfigPackId(configuredId: 'eng-jp', pair: enRu);
      final pack = LanguagePack.byId(id!)!;
      expect(pack.target, enRu.target);
      expect(pack.native, enRu.native_);
      expect(PairRegistry.resolve(id).id, pack.id);
    });
  });

  group('the reader and the reconciler agree on the keys', () {
    test('configuredPair reads exactly what resolveConfigPackId is given',
        () async {
      // If someone renames a key, `configuredPair` silently returns the default
      // pair and the reconciliation then "fixes" the id to match it — so a typo
      // in either place would quietly reset the user to eng-jp. Pinning both
      // against one literal config makes that impossible to miss.
      const cfg = <String, Object?>{
        kConfigTargetLang: 'en',
        kConfigNativeLang: 'ru',
        kConfigPackId: 'eng-jp',
      };
      expect(configuredPair(cfg), enRu);
      expect(resolveConfigPackId(
        configuredId: cfg[kConfigPackId] as String?,
        pair: configuredPair(cfg),
      ), 'ru-en');
    });

    test('and the boot path actually calls it', () async {
      // A reconciler nothing calls is a reconciler that does not work. The gate
      // is structural because `_loadConfig` is a private widget method; this is
      // the smallest honest check that the wiring exists.
      final src = File('lib/src/features/chat/chat_page.dart').readAsStringSync();
      expect(src, contains('resolveConfigPackId('),
          reason: 'boot never reconciles the pair against the pack id');
      // And it must not ALSO keep the old bare assignment, which would run
      // before the reconciler and make the result depend on argument order.
      expect(
        RegExp(r'_configuredPackId\s*=\s*cfg\?\?\[kConfigPackId\]')
            .hasMatch(src),
        isFalse,
        reason: 'the raw config read is still there alongside the reconciler',
      );
    });
  });
}