// Yomitan-format dictionary ZIP importer (Phase 11).
//
// Parses a v3 dictionary archive the same way Yomitan's dictionary-importer.js
// does: index.json must sit at the archive ROOT, term_bank_N.json rows are
// 8-positional fields, empty readings normalize to the expression, bank order
// is preserved, and rows are written in 1,000-record batches with per-batch
// rollback so one corrupt bank never aborts the whole import.
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import 'dictionary_data.dart';
import 'dictionary_store.dart';

/// Result of an import run.
class ImportResult {
  const ImportResult({required this.info, required this.skippedRows});
  final DictionaryInfo info;
  final int skippedRows;
}

final RegExp _termBankName = RegExp(r'^term_bank_\d+\.json$');
final RegExp _tagBankName = RegExp(r'^tag_bank_\d+\.json$');

/// Imports the dictionary at [zipPath] into a fresh [store].
///
/// [onProgress] receives `(banksDone, banksTotal)` after each bank file.
/// Throws [FormatException] when the archive has no root index.json.
ImportResult importDictionaryZip(
  String zipPath,
  DictionaryStore store, {
  void Function(int done, int total)? onProgress,
}) {
  final bytes = File(zipPath).readAsBytesSync();
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (e) {
    throw FormatException('not a readable zip: $e');
  }

  final indexFile = archive.findFile('index.json');
  if (indexFile == null) {
    throw const FormatException(
        'no index.json at archive root — not a Yomitan dictionary zip');
  }
  final index = jsonDecode(utf8.decode(indexFile.content as List<int>)) as Map;
  final title = index['title'] as String? ?? 'Untitled';
  final revision = index['revision'] as String? ?? '';
  final format = index['format'] is int
      ? index['format'] as int
      : (index['version'] is int ? index['version'] as int : 3);

  final bankNames = [
    for (final f in archive.files)
      if (_termBankName.hasMatch(f.name)) f.name,
  ]..sort();
  final tagNames = [
    for (final f in archive.files)
      if (_tagBankName.hasMatch(f.name)) f.name,
  ]..sort();

  var termCount = 0;
  var skipped = 0;
  var done = 0;
  for (final name in bankNames) {
    final f = archive.findFile(name)!;
    final List rows;
    try {
      rows = jsonDecode(utf8.decode(f.content as List<int>)) as List;
    } catch (_) {
      skipped++;
      done++;
      onProgress?.call(done, bankNames.length);
      continue; // corrupt bank → skip, keep importing the rest (Yomitan-like).
    }
    final parsed = <TermEntry>[];
    for (final raw in rows) {
      if (raw is! List) {
        skipped++;
        continue;
      }
      final e = TermEntry.tryParse(raw);
      if (e == null) {
        skipped++;
        continue;
      }
      parsed.add(e);
    }
    if (parsed.isNotEmpty) {
      store.insertTerms(parsed);
      termCount += parsed.length;
      // The alphabet is collected by insertTerms, so every route that writes
      // terms records it. See DictionaryStore.noteAlphabet.
    }
    done++;
    onProgress?.call(done, bankNames.length);
  }

  var tagCount = 0;
  for (final name in tagNames) {
    final f = archive.findFile(name)!;
    try {
      final rows = jsonDecode(utf8.decode(f.content as List<int>)) as List;
      final tags = <(String, String, int, String, double)>[];
      for (final raw in rows) {
        if (raw is! List || raw.length < 5) continue;
        tags.add((
          raw[0].toString(),
          raw.length > 1 ? raw[1].toString() : '',
          raw.length > 2 && raw[2] is num ? (raw[2] as num).toInt() : 0,
          raw.length > 3 ? raw[3].toString() : '',
          raw.length > 4 && raw[4] is num ? (raw[4] as num).toDouble() : 0,
        ));
      }
      if (tags.isNotEmpty) {
        store.insertTags(tags);
        tagCount += tags.length;
      }
    } catch (_) {
      // Corrupt tag bank → note and continue.
    }
  }

  final info = DictionaryInfo(
    title: title,
    revision: revision,
    format: format,
    termCount: termCount,
    tagCount: tagCount,
  );
  store.writeInfo(info);
  // Persisted only after the banks are in: a database whose alphabet is missing
  // scans as nothing, and a half-written one is worse than no dictionary.
  store.writeAlphabet();
  return ImportResult(info: info, skippedRows: skipped);
}