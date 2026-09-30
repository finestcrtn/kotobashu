// The switch did nothing, twice over, and both times the ONLY evidence was a log
// line the user would never see.
//
//  1. `_applyPack` called `packs.attach(levelSeed: null)` with no
//     `seedFromBundle`, so selecting ru-en created an empty folder and every
//     read fell back to eng-jp.
//  2. `_writeConfig` derived the pack id from `_pack`, which is
//     `_packs?.pack` — and the config write happens BEFORE
//     `packs.select(pack)`, by design, because STT's script check reads the
//     config pair first. So `packId` was written with the OLD pack's value.
//     The pair changed, the pack id did not, and the next launch reverted.
//
// Number 2 is the more interesting one, because it is an ORDERING bug between
// two pieces of state, and nothing about either is wrong on its own. These
// tests pin the ordering and the argument, because "the config write must
// record the pack being switched to" is not expressible as a unit test on
// `_writeConfig` alone — it only misbehaves when called before the resolver
// moves.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pair_config.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

const _chatPage = 'lib/src/features/chat/chat_page.dart';

void main() {
  group('the switch records the pack it switched TO', () {
    test('every _writeConfig that sets a pair also sets a pack id', () async {
      // `_writeConfig` reads `_pack.id` as its default, which is correct for the
      // boot path (the resolver already points at the right pack) and WRONG for
      // the switch path (it has not moved yet). Making the id an argument means
      // the switch cannot forget it by accident; this gate means it cannot forget
      // it by omission either.
      final src = File(_chatPage).readAsStringSync();

      final calls = RegExp(
        r'_writeConfig\((?:[^()]|\([^()]*\))*\)',
        dotAll: true,
      ).allMatches(src);
      final withPair = [
        for (final m in calls)
          if (m.group(0)!.contains('languagePair:')) m.group(0)!
      ];
      expect(withPair, isNotEmpty,
          reason: 'no _writeConfig call sets a language pair — did the switch '
              'path change?');

      final missing = [
        for (final c in withPair)
          if (!c.contains('packId:')) c.replaceAll(RegExp(r'\s+'), ' '),
      ];
      expect(missing, isEmpty,
          reason: 'these set a pair but not a pack id, so the pair and the pack '
              'can disagree on disk:\n${missing.join("\n")}');
    });

    test('the resolver is deliberately moved AFTER the config write', () async {
      // Not a style rule. The order is load-bearing:
      //   - config pair first, because STT's script check reads the config pair
      //     and switching it early would route Russian text through an English
      //     recogniser mid-switch;
      //   - resolver second, because the resolver's folder is not attached yet
      //     and an early swap would read the new pack's empty shipped text.
      // Which means `_pack` is stale at the config write — the reason the id is
      // a parameter. If someone "cleans this up" by moving the select earlier,
      // the first prompt read falls back to an empty pack.
      final src = File(_chatPage).readAsStringSync();
      final writeIdx = src.indexOf('await _writeConfig(languagePair: pair');
      final selectIdx = src.indexOf('packs.select(pack)');
      expect(writeIdx, greaterThan(0));
      expect(selectIdx, greaterThan(0));
      expect(writeIdx, lessThan(selectIdx),
          reason: 'the resolver now moves before the config write; either the '
              'comment above _applyPack is wrong, or the switch has a new '
              'ordering bug');
    });

    test('and the id written is the argument, not the resolver', () async {
      // Guards against someone "simplifying" the parameter away by reading
      // `_pack` again. That is precisely the bug.
      final src = File(_chatPage).readAsStringSync();
      expect(src, contains('cfg[kConfigPackId] = packId ?? _pack.id;'),
          reason: 'the config write must prefer its packId argument');
    });
  });

  group('a switch round-trips through the config', () {
    // The end-to-end property, expressed on the config layer alone: what the
    // switch writes is what the NEXT launch reads. The `chat_page` half is
    // covered by the gates above, because driving a widget's private methods is
    // not worth the fixture.
    test('the id a switch writes is the one the next launch resolves', () async {
      // This is what number 2 broke: the pair was written, the id was not, so
      // `configuredPair` said Russian and `resolve` said eng-jp.
      for (final pack in LanguagePack.all) {
        final pair = LanguagePair(target: pack.target, native_: pack.native);
        final cfg = <String, Object?>{};
        cfg[kConfigTargetLang] = pair.target;
        cfg[kConfigNativeLang] = pair.native_;
        cfg[kConfigPackId] = pack.id;

        expect(configuredPair(cfg), pair,
            reason: 'the pair does not survive the round trip');
        expect(PairRegistry.resolve(cfg[kConfigPackId] as String?).id, pack.id,
            reason: '${pack.id} was not the pack the next launch would load');
      }
    });

    test('a pair with NO id would fall back — which is why the id matters',
        () async {
      // The two ids for one pair: the config's `eng-jp` and the file folder's
      // `ja-en`. These have already been conflated once, so the fallback is not
      // hypothetical: get the id wrong and the app quietly loads a different
      // pack than the one the user picked.
      final resolved = PairRegistry.resolve(null);
      // Without the id it lands on the default pack — the previous pair.
      expect(resolved.id, isNot('ru-en'),
          reason: 'if the no-id fallback already finds ru-en, the whole class of '
              'bug is smaller than assumed and the gates above matter less');
    });
  });
}