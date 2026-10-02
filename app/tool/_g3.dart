import 'dart:io';
import 'package:kotoba/src/features/lookup/dictionary_importer.dart';
import 'package:kotoba/src/features/lookup/dictionary_store.dart';
import 'package:kotoba/src/features/lookup/plain_entry.dart';
void main() {
  print('');
  final dir = Directory.systemTemp.createTempSync('kotoba_g3_');
  final store = DictionaryStore.open('${dir.path}/g.db');
  importDictionaryZip('/home/finestcrtn/.local/share/com.kotoba.kotoba/references/en-ru/dictionaries/wty-en-ru-gloss.zip', store);
  for (final w in ['want', 'shop']) {
    final p = parsePlainEntry(store.findBySurface(w).first.glossTexts.join('\n'), headword: w);
    print('  == $w ==');
    print('     header : ${p.headerNote}');
    for (final u in p.unstructured) print('     block  : ${u.length > 96 ? u.substring(0,96)+"..." : u}');
  }
  store.close(); dir.deleteSync(recursive: true);
}
