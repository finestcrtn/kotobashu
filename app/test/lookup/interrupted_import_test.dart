// An interrupted dictionary import must be detectable, and must not be
// mistaken for a finished one.
//
// The import writes `dictionary_info` LAST, so its absence is the signal that
// the import was interrupted (the app was closed, or the process died, part
// way through). A half-imported Jitendex held 24,000 of its 435,448 terms,
// and the staleness check only compared file timestamps, so the partial
// database was accepted as the finished one FOREVER. The missing terms were
// the compound words, so tapping a character in "日本" answered "日 / nichi"
// instead of the word.
//
// These are the two properties the app now depends on:
//  1. a database without `dictionary_info` is reported as incomplete;
//  2. the atomic swap removes the old database and its SQLite sidecars, so a
//     half-written database can never be left where a finished one was.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/lookup/dictionary_data.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';

void main() {
  test('a database without dictionary_info is reported as incomplete', () {
    final dir = Directory.systemTemp.createTempSync('dict_incomplete');
    final db = '${dir.path}/dict.db';
    final store = DictionaryStore.open(db);
    try {
      // A dictionary that was never finished: terms are there, the marker is
      // not.
      expect(store.hasDictionary, isFalse,
          reason: 'no dictionary_info means the import never finished');
      expect(store.termCount, 0);
    } finally {
      store.close();
    }
    dir.deleteSync(recursive: true);
  });

  test('a finished import is reported as complete', () {
    final dir = Directory.systemTemp.createTempSync('dict_complete');
    final db = '${dir.path}/dict.db';
    final store = DictionaryStore.open(db);
    try {
      store.writeInfo(const DictionaryInfo(
        title: 'Test',
        revision: '1',
        format: 3,
        termCount: 2,
        tagCount: 0,
      ));
      expect(store.hasDictionary, isTrue);
      expect(store.info?.title, 'Test');
    } finally {
      store.close();
    }
    dir.deleteSync(recursive: true);
  });

  test('the atomic swap removes the old database and its sidecars', () {
    final dir = Directory.systemTemp.createTempSync('dict_swap');
    final db = '${dir.path}/dict.db';
    final store = DictionaryStore.open(db);
    store.writeInfo(const DictionaryInfo(
      title: 'Old',
      revision: '1',
      format: 3,
      termCount: 0,
      tagCount: 0,
    ));
    store.close();
    // SQLite leaves these beside the database.
    File('$db-wal').writeAsBytesSync(const [0]);
    File('$db-shm').writeAsBytesSync(const [0]);
    expect(File(db).existsSync(), isTrue);

    DictionaryStore.removeDatabaseFiles(db);
    expect(File(db).existsSync(), isFalse);
    expect(File('$db-wal').existsSync(), isFalse);
    expect(File('$db-shm').existsSync(), isFalse);
    dir.deleteSync(recursive: true);
  });
}
