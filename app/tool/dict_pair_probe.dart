// Does a non-Japanese dictionary actually work end to end?
//
// The claim being tested: the lookup scanner used to ask "is this a Japanese
// word character?", so an English dictionary could never be reached -- Latin
// letters failed that test before any query ran, and the tap resolved nothing no
// matter what the database contained.
//
// So: import the real ru-en archive into a real database, read the alphabet the
// import recorded, and resolve taps in English text. If the alphabet is Latin and
// the taps resolve, the dictionary defines its own language and one engine serves
// any pair.
//
//   dart run tool/dict_pair_probe.dart [path-to-zip]
import 'dart:io';

import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/japanese_deinflector.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

Future<void> main(List<String> args) async {
  final zip = args.isNotEmpty ? args.first : 'assets/packs/ru-en/dictionaries/en-ru.zip';
  final dir = await Directory.systemTemp.createTemp('kotoba_dict_');
  final dbPath = '${dir.path}/probe.db';
  stdout.writeln('importing $zip\n');

  final sw = Stopwatch()..start();
  final store = DictionaryStore.open(dbPath);
  final result = importDictionaryZip(zip, store);
  sw.stop();

  stdout.writeln('  ${result.info}');
  stdout.writeln('  skipped rows: ${result.skippedRows}');
  stdout.writeln('  import took ${sw.elapsedMilliseconds}ms');
  stdout.writeln('  db size: ${(File(dbPath).lengthSync() / 1048576).toStringAsFixed(1)} MB');

  final alpha = store.readAlphabet();
  final shown = alpha.where((c) => c > 32).toList()..sort();
  stdout.writeln('\n  alphabet recorded from headwords: ${alpha.length} chars');
  stdout.writeln('  printable: '
      '${shown.take(80).map((c) => c >= 32 && c < 127 ? String.fromCharCode(c) : 'U+${c.toRadixString(16)}').join('')}');

  var kana = false, han = false, latin = 0;
  for (final c in alpha) {
    if (c >= 0x3040 && c <= 0x30FF) kana = true;
    if (c >= 0x4E00 && c <= 0x9FFF) han = true;
    if (c >= 0x41 && c <= 0x7A) latin++;
  }
  stdout.writeln('  latin=$latin  kana=$kana  han=$han');
  stdout.writeln('  -> deinflection adds nothing to Latin headwords: '
      '${deinflect('really').length == 1} '
      '(must be true: there is no language branch, so this must be inert)');

  final engine = LookupEngine(store);
  stdout.writeln('\n  tap resolution:');
  // Each case is (text, tap offset, what it should find).
  const cases = [
    ('I really liked that film.', 2, 'a single word'),
    ('I really liked that film.', 15, 'a single word'),
    ('Could you say it ad hoc?', 16, 'a two-word phrase'),
    ('We use an adding machine here.', 12, 'a two-word phrase'),
    ('привет как дела', 0, 'Cyrillic — must NOT resolve'),
    ('東京に行きます', 0, 'Japanese — must NOT resolve'),
  ];
  var ok = 0, miss = 0, wrong = 0;
  for (final (text, at, note) in cases) {
    final r = engine.resolve(text, at);
    final got = r == null ? '(nothing)' : '«${r.primary.expression}»';
    final expectNothing = note.contains('must NOT');
    final good = expectNothing ? r == null : r != null;
    if (expectNothing) {
      if (r == null) {
        ok++;
      } else {
        wrong++;
      }
    } else {
      if (r != null) {
        ok++;
      } else {
        miss++;
      }
    }
    stdout.writeln('    ${good ? 'PASS' : 'FAIL'}  tap @$at in '
        '"$text" -> $got   ($note)');
  }
  stdout.writeln('\n  $ok passed, $miss missed, $wrong wrongly resolved');

  // A database with no dictionary behind it must be inert, not throw.
  final empty = DictionaryStore.open('${dir.path}/empty.db');
  final emptyEngine = LookupEngine(empty);
  stdout.writeln('  empty dictionary resolves a tap to '
      '${emptyEngine.resolve('hello world', 2)?.source ?? 'nothing'} '
      '(must be nothing)');

  store.close();
  empty.close();
  await dir.delete(recursive: true);
  if (miss > 0 || wrong > 0) exitCode = 1;
}
