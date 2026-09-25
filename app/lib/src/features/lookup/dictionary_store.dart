// SQLite-backed store for Yomitan-format dictionaries (Phase 11).
//
// Uses the `sqlite3` package directly (dart:ffi — no Flutter plugin), so it
// works in isolates and in headless tools. Replicates Yomitan's read path:
// EXACT-key lookups on expression/reading B-tree indexes with a visited-set
// dedup (a term whose reading equals its expression lives in both indexes).
// Glossary stays a JSON blob in storage, parsed at the UI boundary.
library;

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'dictionary_data.dart';

/// A resolved dictionary hit: the matched surface text ([source]) plus its
/// ranked entries.
typedef LookupMatch = ({String source, List<TermEntry> entries});

class DictionaryStore {
  DictionaryStore._(this._db);
  final Database _db;

  /// Opens (creating) the dictionary database at [path]. Uses the system
  /// libsqlite3 / bundled lib on desktop.
  static DictionaryStore open(String path) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    _createSchema(db);
    return DictionaryStore._(db);
  }

  static void _createSchema(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS terms(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        dictionary TEXT NOT NULL DEFAULT '',
        expression TEXT NOT NULL,
        reading TEXT NOT NULL,
        definition_tags TEXT NOT NULL DEFAULT '',
        rules TEXT NOT NULL DEFAULT '',
        score REAL NOT NULL DEFAULT 0,
        glossary TEXT NOT NULL DEFAULT '[]',
        sequence INTEGER NOT NULL DEFAULT 0,
        term_tags TEXT NOT NULL DEFAULT ''
      );
      CREATE INDEX IF NOT EXISTS idx_terms_expression ON terms(expression);
      CREATE INDEX IF NOT EXISTS idx_terms_reading ON terms(reading);
      CREATE TABLE IF NOT EXISTS dictionary_info(
        id INTEGER PRIMARY KEY CHECK (id = 1),
        title TEXT NOT NULL,
        revision TEXT NOT NULL,
        format INTEGER NOT NULL,
        term_count INTEGER NOT NULL,
        tag_count INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS tags(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        dictionary TEXT NOT NULL DEFAULT '',
        name TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT '',
        sort_order INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT '',
        score REAL NOT NULL DEFAULT 0
      );
    ''');
  }

  /// Whether the database already holds an imported dictionary.
  bool get hasDictionary {
    final rs = _db.select('SELECT COUNT(*) AS n FROM dictionary_info');
    return (rs.first['n'] as int) > 0;
  }

  DictionaryInfo? get info {
    final rs = _db.select('SELECT * FROM dictionary_info WHERE id = 1');
    if (rs.isEmpty) return null;
    return DictionaryInfo(
      title: rs.first['title'] as String,
      revision: rs.first['revision'] as String,
      format: rs.first['format'] as int,
      termCount: rs.first['term_count'] as int,
      tagCount: rs.first['tag_count'] as int,
    );
  }

  int get termCount {
    final rs = _db.select('SELECT COUNT(*) AS n FROM terms');
    return rs.first['n'] as int;
  }

  /// Inserts rows in [batch]es of [batchSize] rows wrapped in transactions.
  /// A failing batch rolls back and rethrows (importer decides whether to
  /// continue); bank order is preserved.
  void insertTerms(List<TermEntry> rows, {int batchSize = 1000}) {
    final stmt = _db.prepare(
        'INSERT INTO terms(dictionary, expression, reading, definition_tags, '
        'rules, score, glossary, sequence, term_tags) '
        'VALUES (?,?,?,?,?,?,?,?,?)');
    try {
      for (var i = 0; i < rows.length; i += batchSize) {
        final batch = rows.sublist(
            i, i + batchSize > rows.length ? rows.length : i + batchSize);
        _db.execute('BEGIN');
        try {
          for (final r in batch) {
            stmt.execute([
              r.dictionary,
              r.expression,
              r.reading,
              r.definitionTags,
              r.rules,
              r.score,
              encodeGlossary(r.glossary),
              r.sequence,
              r.termTags,
            ]);
          }
          _db.execute('COMMIT');
        } catch (_) {
          _db.execute('ROLLBACK');
          rethrow;
        }
      }
    } finally {
      stmt.dispose();
    }
  }

  void insertTags(List<(String, String, int, String, double)> rows) {
    final stmt = _db.prepare(
        'INSERT INTO tags(dictionary, name, category, sort_order, notes, score) '
        'VALUES (\'\',?,?,?,?,?)');
    try {
      _db.execute('BEGIN');
      try {
        for (final (name, category, order, notes, score) in rows) {
          stmt.execute([name, category, order, notes, score]);
        }
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
    } finally {
      stmt.dispose();
    }
  }

  void writeInfo(DictionaryInfo info) {
    _db.execute(
        'INSERT OR REPLACE INTO dictionary_info(id, title, revision, format, '
        'term_count, tag_count) VALUES (1,?,?,?,?,?)',
        [info.title, info.revision, info.format, info.termCount, info.tagCount]);
  }

  /// Exact-key lookup on BOTH the expression and reading indexes (Yomitan's
  /// normal read path — no range scans), merged with a visited-set dedup.
  /// Returns entries for [source] in row order (ranking is the engine's job).
  List<TermEntry> findBySurface(String source) {
    final visited = <int>{};
    final out = <TermEntry>[];
    for (final col in ['expression', 'reading']) {
      final rs = _db.select(
          'SELECT * FROM terms WHERE $col = ? ORDER BY score DESC',
          [source]);
      for (final row in rs) {
        final id = row['id'] as int;
        if (visited.contains(id)) continue;
        visited.add(id);
        final e = _rowToEntry(row);
        if (e != null) out.add(e);
      }
    }
    return out;
  }

  static TermEntry? _rowToEntry(Row row) {
    final glossary = <Gloss>[];
    for (final g in jsonDecode(row['glossary'] as String) as List) {
      final gloss = TermEntry.parseGloss(g);
      if (gloss != null) glossary.add(gloss);
    }
    return TermEntry(
      expression: row['expression'] as String,
      reading: row['reading'] as String,
      definitionTags: row['definition_tags'] as String,
      rules: row['rules'] as String,
      score: (row['score'] as num).toDouble(),
      glossary: glossary,
      sequence: row['sequence'] as int,
      termTags: row['term_tags'] as String,
      dictionary: row['dictionary'] as String,
    );
  }

  void close() {
    _db.dispose();
  }
}

/// Encodes a glossary list as the JSON blob stored in SQLite.
String encodeGlossary(List<Gloss> glossary) =>
    jsonEncode([for (final g in glossary) g.toJson()]);

/// Decodes a stored glossary JSON blob back into [Gloss] objects.
List<Gloss> decodeGlossary(String json) {
  final out = <Gloss>[];
  final list = jsonDecode(json);
  if (list is! List) return out;
  for (final raw in list) {
    final g = TermEntry.parseGloss(raw);
    if (g != null) out.add(g);
  }
  return out;
}

extension on Gloss {
  Object toJson() => switch (this) {
        TextGloss t => t.text,
        StructuredGloss s => {'type': 'structured-content', 'content': s.raw},
        ImageGloss i => i.raw,
        DeinflectionGloss d => [d.baseTerm, d.rules],
      };
}