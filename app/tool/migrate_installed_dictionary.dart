// One-time repair of the dictionary already installed on this machine.
//
// Per-pair naming moved the database to dictionaries/<pair>/jitendex.db, and the
// alphabet table did not exist before this change. Left alone, the app would
// find the database, report the dictionary ready, and resolve every tap to
// nothing -- so the repair runs here, once, and is verified rather than assumed.
//
//   dart run tool/migrate_installed_dictionary.dart
import 'dart:io';

import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

void main(List<String> args) {
  final path = args.isNotEmpty ? args.first : '/tmp/jitendex_copy.db';
  if (!File(path).existsSync()) {
    print('  nothing to migrate at $path');
    return;
  }
  final store = DictionaryStore.open(path);
  print('  terms: ${store.termCount}');
  print('  indexes rebuilt: ${store.ensureLookupIndexes()}');
  print('  had alphabet: ${store.hasAlphabet}');
  print('  alphabet has W? ${store.isWordChar('W'.codeUnitAt(0))}  '
        'w? ${store.isWordChar('w'.codeUnitAt(0))}');
  if (store.hasAlphabet) {
    print('  already had an alphabet');
  }
  // Refreshed unconditionally. An alphabet written before case variants were
  // recorded is present but incomplete: it knows 'w' and not 'W', so the scanner
  // refuses a tap on a capital before any query runs — and that is invisible
  // because lookup still works perfectly on lowercase text.
  final sw = Stopwatch()..start();
  final n = store.repairAlphabet();
  sw.stop();
  print('  alphabet: $n chars in ${sw.elapsedMilliseconds}ms');
  final after = LookupEngine(store);
  for (final (t, i, n) in const [
    ('勉強しています。', 0, 'kanji'),
    ('すずきです。', 1, 'kana reading'),
    ('私は athelete です', 2, 'latin must not resolve'),
    ('THIS IS A TEST', 0, 'capitals, kanji dictionary'),
    ('english', 0, 'lowercase'),
  ]) {
    print('  ${after.resolve(t, i)?.primary.expression ?? 'NULL'}  ($n)');
  }
  store.close();
  print('  done — $path');
}
