// Case handling and word boundaries, measured against the real dictionary.
//
// Two reported failures, and they may be one bug or two:
//   * tapping "what" answers "hat"
//   * ALL CAPS are ignored, and "I" never resolves
//
// Both are answered by the same probe so they cannot be reasoned about apart:
// for each tap position, what came back and from which candidate.
import 'dart:io';

import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/lookup_engine.dart';

void main(List<String> args) {
  final zip = args.isNotEmpty
      ? args.first
      : 'assets/packs/ru-en/dictionaries/en-ru.zip';
  final dir = Directory.systemTemp.createTempSync('kotoba_case_');
  final store = DictionaryStore.open('${dir.path}/c.db');
  importDictionaryZip(zip, store);

  // --- what is actually in the dictionary? -------------------------------
  final wanted = ['what', 'hat', 'I', 'i', 'WHAT', 'What', 'this', 'is', 'a',
    'Hello', 'hello', 'HELLO', 'The', 'the', 'AND', 'and', 'English'];
  print('  direct lookups (exact, case-sensitive):');
  for (final w in wanted) {
    final n = store.findBySurface(w).length;
    print('    ${w.padRight(10)} -> ${n == 0 ? "NOT IN DICTIONARY" : "${n} entry(ies)"}');
  }

  var upper = 0, lower = 0, mixed = 0, total = 0;
  for (final e in store.sampleExpressions(limit: 200000)) {
    total++;
    if (e == e.toLowerCase()) {
      lower++;
    } else if (e == e.toUpperCase()) {
      upper++;
    } else {
      mixed++;
    }
  }
  print('\n  headword casing across ALL $total entries:');
  print('    all-lower $lower | all-UPPER $upper | mixed $mixed');
  final upperSamples = store
      .sampleExpressions(limit: 200000)
      .where((e) => e == e.toUpperCase() && e != e.toLowerCase())
      .take(12)
      .toList();
  print('    all-UPPER examples: $upperSamples');

  // --- what does a tap actually return? -----------------------------------
  final engine = LookupEngine(store);
  print('\n  taps, character by character:');
  for (final text in const [
    'what is this',
    'I am here',
    'THIS IS A TEST',
    'Hello world',
  ]) {
    print('    "$text"');
    for (var i = 0; i < text.length; i++) {
      final r = engine.resolve(text, i);
      if (r == null) continue;
      final flag = r.source == text.trim() ? '' : '   <-- NOT THE TAPPED WORD';
      print('      tap @$i "${text[i]}" -> source "${r.source}" '
          '= "${r.primary.expression}"$flag');
    }
  }

  store.close();
  dir.deleteSync(recursive: true);
}
