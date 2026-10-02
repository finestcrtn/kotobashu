// Can the last language-specific branch simply be deleted?
//
// The lookup engine used to ask "is this dictionary Japanese?" to decide whether
// to run the deinflector. That is the only place left where the engine knows what
// language it is looking at, and the whole design says it should not.
//
// Running the deinflector unconditionally would be simpler still -- one less
// branch, no flag, no scan. But "simpler" is not the question. The question is
// whether it is SAFE, and the risk is concrete: Japanese deinflection rewrites
// surface forms by stripping and swapping suffixes, and some of those rewrites of
// an English word are themselves English words. If deinflect("makes") contains
// "make", then a dictionary that has both entries answers a tap on "makes" with
// "make" -- a confidently wrong translation, which is worse than no lookup.
//
// So measure it. If deinflection never produces a false positive against a real
// dictionary of another language, delete the branch. If it does, the branch has
// to stay and the honest gate is the dictionary's own data (8.5% of Jitendex
// terms carry deinflection rules; 0% of the ru-en ones do).
import 'dart:io';

import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/japanese_deinflector.dart';

void main(List<String> args) {
  final zip = args.isNotEmpty
      ? args.first
      : 'assets/packs/ru-en/dictionaries/en-ru.zip';
  final dir = Directory.systemTemp.createTempSync('kotoba_deinf_');
  final store = DictionaryStore.open('${dir.path}/d.db');
  importDictionaryZip(zip, store);

  // EVERY headword, not a sample. A LIMIT-ed scan returns whatever sorts first,
  // and what sorts first here is the "00-database..." junk PyGlossary left in --
  // so a 4,000-row sample tested almost nothing real and reported a clean result
  // that meant very little. 50k deinflections is cheap; guessing is not.
  final words = store.sampleExpressions(limit: 200000);
  print('  testing ALL ${words.length} distinct headwords');

  var falsePositives = 0, extraCandidates = 0, checked = 0;
  final examples = <String>[];
  for (final w in words) {
    final variants = deinflect(w);
    checked++;
    for (final v in variants) {
      if (v == w) continue;
      extraCandidates++;
      if (store.findBySurface(v).isNotEmpty) {
        falsePositives++;
        if (examples.length < 12) {
          examples.add('$w -> "$v" (${store.findBySurface(v).first.expression})');
        }
      }
    }
  }

  print('  deinflect() produced $extraCandidates non-identity candidates '
      'from $checked words');
  print('  FALSE POSITIVES: $falsePositives');
  for (final e in examples) {
    print('    $e');
  }
  print(falsePositives == 0
      ? '  => safe to run unconditionally; the branch can be deleted'
      : '  => NOT safe; the dictionary-declares-rules gate is required');

  store.close();
  dir.deleteSync(recursive: true);
}
