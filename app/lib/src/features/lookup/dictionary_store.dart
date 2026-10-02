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
    final store = DictionaryStore._(db);
    store._alphabet.addAll(store.readAlphabet());
    return store;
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
      -- Every character that appears in this dictionary's headwords.
      --
      -- This is what makes lookup language-agnostic. The tap scanner used to ask
      -- "is this a Japanese word character?", so a Latin dictionary could never be
      -- reached: Cyrillic and Latin both failed the test before any query ran.
      -- The dictionary now describes its own alphabet, so whatever it contains is
      -- what the scanner expands through -- kana and kanji for a Japanese
      -- dictionary, letters for a Russian learner's English one. Recorded during
      -- the import, which is the only moment every headword is in hand.
      CREATE TABLE IF NOT EXISTS alphabet(
        code_unit INTEGER PRIMARY KEY
      );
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

  /// Up to [limit] distinct headwords, for tooling that needs to know what this
  /// dictionary actually contains.
  ///
  /// Not on the lookup path -- the engine never enumerates, it only probes. This
  /// exists so a dictionary can be interrogated without guessing at its contents:
  /// which scripts it uses, whether it has phrases, and whether a transformation
  /// meant for another language would hit a real entry. Served by the expression
  /// index, so it is a scan of the index rather than of the table.
  List<String> sampleExpressions({int limit = 1000}) {
    final out = <String>[];
    for (final row in _db.select(
        'SELECT DISTINCT expression FROM terms LIMIT ?', [limit])) {
      final v = row['expression'];
      if (v is String) out.add(v);
    }
    return out;
  }

  /// How many terms in this dictionary carry deinflection rules.
  ///
  /// The dictionary declaring what it supports, rather than the engine deciding by
  /// script: 8.5% of Jitendex's terms do, and none of the ru-en ones do.
  ///
  /// NOT on the lookup path -- `rules` has no index, so this scans every row
  /// (435k for Jitendex). It answers "what is this dictionary", once, for tooling
  /// and for deciding at import time whether to record the flag that the engine
  /// then reads from memory.
  int termsWithRules() {
    final rs = _db.select(
        "SELECT COUNT(*) AS n FROM terms WHERE rules IS NOT NULL AND rules != ''");
    return rs.first['n'] as int;
  }

  /// Inserts rows in [batch]es of [batchSize] rows wrapped in transactions.
  /// A failing batch rolls back and rethrows (importer decides whether to
  /// continue); bank order is preserved.
  /// The characters seen in headwords so far. Collected during the import --
  /// the only moment every expression is available -- and written by
  /// [writeAlphabet].
  final Set<int> _alphabet = <int>{};

  /// True when [codeUnit] can be part of a headword in this dictionary.
  ///
  /// Spaces are included when the dictionary has multi-word entries (this one has
  /// 1,967 of them), so phrase lookup works; they are not word characters in
  /// Japanese, which has no spaces, so the two fall out of the same rule.
  bool isWordChar(int codeUnit) => _alphabet.contains(codeUnit);

  /// Collects the characters of one headword. Called per row on every insert.
  void noteAlphabet(String text) {
    for (final c in text.codeUnits) {
      _alphabet.add(c);
    }
  }

  /// Whether this dictionary has an alphabet to scan with.
  ///
  /// False for a database imported before the alphabet existed, and false for
  /// an empty one -- and an empty alphabet means every tap resolves nothing, so
  /// callers check this rather than assuming a store is usable.
  bool get hasAlphabet => _alphabet.isNotEmpty;

  /// Rebuilds the alphabet from the expressions already stored.
  ///
  /// Only needed for a database written before the alphabet existed: 435,448 rows
  /// scan in about 0.6s, once, after which the answer is persisted. Synchronous
  /// on purpose -- it is a repair, run from a background isolate by the caller,
  /// never on the UI isolate where a multi-second stall would freeze the app.
  int repairAlphabet() {
    _alphabet.clear();
    for (final row in _db.select('SELECT expression, reading FROM terms')) {
      final e = row['expression'];
      if (e is String) noteAlphabet(e);
      final r = row['reading'];
      if (r is String) noteAlphabet(r);
    }
    writeAlphabet();
    return _alphabet.length;
  }

  /// Persists the collected alphabet and loads it back into memory.
  void writeAlphabet() {
    _db.execute('DELETE FROM alphabet;');
    final batch = _db.prepare(
        'INSERT OR IGNORE INTO alphabet(code_unit) VALUES (?)');
    for (final c in _alphabet) {
      batch.execute([c]);
    }
    batch.dispose();
  }

  /// Reads the alphabet. Returns an empty set for a database built before this
  /// existed -- the scanner then matches nothing, which is the same inert
  /// behaviour as having no dictionary at all.
  Set<int> readAlphabet() {
    final out = <int>{};
    try {
      for (final row in _db.select('SELECT code_unit FROM alphabet')) {
        final v = row['code_unit'];
        if (v is int) out.add(v);
      }
    } catch (_) {
      return <int>{};
    }
    return out;
  }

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
            // Here, not only in the importer. The alphabet is what makes lookup
            // work at all, so a store filled by any other route -- a test, a
            // rebuild, a future importer -- has to record it too. Leaving it to
            // one caller meant a database that imported fine looked up nothing.
            //
            // BOTH the expression and the reading. Reading expressions alone
            // looked correct and was not: for Japanese the kana is nearly all in
            // the reading (鈴木 is kanji, すずき is kana), so a scan built from
            // expressions rejected a tap on ず with "not a word character" while
            // the very entry that defines it sat in the database. Tapping a
            // reading is the normal case, not an edge case.
            noteAlphabet(r.expression);
            noteAlphabet(r.reading);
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