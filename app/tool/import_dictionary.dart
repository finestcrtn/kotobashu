// Headless dictionary import + lookup probe (Phase 11).
//
//   dart run tool/import_dictionary.dart --zip <path.zip> --db <path.db> [--force]
//     imports a Yomitan-format dictionary into a SQLite db and prints a summary.
//   --probe "some 日本語 text" --tap N  runs the lookup engine on that text and
//     prints the resolved term + ranked entries (one-shot verification without
//     the GUI).
//
// Examples:
//   dart run tool/import_dictionary.dart \
//     --zip ~/.local/share/com.kotoba.kotoba/dictionaries/JMnedict.zip \
//     --db ~/.local/share/com.kotoba.kotoba/dictionaries/jmnedict.db
//   dart run tool/import_dictionary.dart --db ... \
//     --probe "えぇ、ペットか。魚はいいですね。京都に行きたい。" --tap 9
import 'dart:io';

import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

void main(List<String> args) {
  String? zip;
  String? db;
  String? probe;
  var tap = -1;
  var force = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--zip':
        zip = args[++i];
      case '--db':
        db = args[++i];
      case '--force':
        force = true;
      case '--probe':
        probe = args[++i];
      case '--tap':
        tap = int.parse(args[++i]);
    }
  }
  if (db == null) {
    stderr.writeln(
        'usage: import_dictionary --zip <zip> --db <db> [--force] [--probe text --tap N]');
    exit(2);
  }

  if (!File(db).existsSync() || force) {
    if (zip == null) {
      stderr.writeln('--zip required when db is missing or --force');
      exit(2);
    }
    final store = DictionaryStore.open(db);
    final sw = Stopwatch()..start();
    final result = importDictionaryZip(zip, store,
        onProgress: (done, total) {
          stdout.writeln('  bank $done/$total');
        });
    sw.stop();
    stdout.writeln('DONE import: ${result.info}');
    stdout.writeln('  elapsed ${sw.elapsedMilliseconds} ms, skipped rows: ${result.skippedRows}');
    stdout.writeln('  stored term count: ${store.termCount}');
    store.close();
  } else {
    stdout.writeln('DB exists — skipping import (use --force to reimport).');
  }

  if (probe != null) {
    final store = DictionaryStore.open(db);
    stdout.writeln('info: ${store.info}');
    final engine = LookupEngine(store);
    if (tap < 0) tap = probe.length ~/ 2;
    final r = engine.resolve(probe, tap);
    if (r == null) {
      stdout.writeln('PROBE: no term resolved at tap=$tap in «$probe»');
    } else {
      stdout.writeln('PROBE text «$probe» tap=$tap');
      stdout.writeln('  → source «${r.source}» at [${r.start}..${r.end})  '
          'char at tap = «${probe[tap]}»');
      for (var i = 0; i < r.entries.length && i < 8; i++) {
        stdout.writeln('   #${i + 1} ${r.entries[i].summary}');
      }
    }
    store.close();
  }
}