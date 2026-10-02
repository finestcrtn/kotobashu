// The installed Jitendex database, which predates the alphabet table.
//
// It is the one dictionary that already exists on this machine, and it is the
// exact case the repair exists for: 435k rows that import fine, look up nothing,
// and report themselves ready. A test with a 9-term fixture proves the repair
// runs; only this proves it survives a real database.
import 'dart:io';

import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

void main(List<String> args) {
  final path = args.isNotEmpty ? args.first : '/tmp/jitendex_copy.db';

  final store = DictionaryStore.open(path);
  print('  terms: ${store.termCount}');
  print('  hasAlphabet: ${store.hasAlphabet} (must be false for a legacy db)');

  final engine = LookupEngine(store);
  const before = '勉強しています。';
  print('  BEFORE repair: ${engine.resolve(before, 0)?.primary.expression ?? 'NULL'}'
      '  <- the silent failure: every tap does nothing');

  final sw = Stopwatch()..start();
  final n = store.repairAlphabet();
  sw.stop();
  print('  repair: $n chars in ${sw.elapsedMilliseconds}ms');

  final after = LookupEngine(store);
  for (final (text, at, note) in const [
    ('勉強しています。', 0, 'kanji headword'),
    ('勉強しています。', 2, 'same entry from a later character'),
    ('すずきです。', 1, 'kana reading'),
    ('東京に行きます', 0, 'place name'),
    ('私は athelete です', 2, 'Latin: must NOT resolve'),
  ]) {
    final r = after.resolve(text, at);
    print('  ${r == null ? 'NULL  ' : '«${r.primary.expression}»'}  '
        'tap @$at "$text"  ($note)');
  }

  // And persisted, so the second launch does not pay for it again.
  store.close();
  final again = DictionaryStore.open(path);
  print('  reopened hasAlphabet: ${again.hasAlphabet} (must be true)');
  print('  reopened resolve: '
      '${LookupEngine(again).resolve('勉強しています。', 0)?.primary.expression ?? 'NULL'}');
  again.close();
}
