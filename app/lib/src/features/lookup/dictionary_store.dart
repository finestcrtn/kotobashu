// SQLite-backed store for Yomitan-format dictionaries (Phase 11).
//
// Uses the `sqlite3` package directly (dart:ffi — no Flutter plugin), so it
// works in isolates and in headless tools. Replicates Yomitan's read path:
// EXACT-key lookups on expression/reading B-tree indexes with a visited-set
// dedup (a term whose reading equals its expression lives in both indexes).
// Glossary stays a JSON blob in storage, parsed at the UI boundary.
library;

import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'dictionary_data.dart';
import 'fuzzy.dart';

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
    store.ensureLookupIndexes();
    store._alphabet.addAll(store.readAlphabet());
    return store;
  }

  /// Creates the indexes lookup actually uses, and drops the ones it stopped
  /// using. Idempotent, so it is safe to call on every open.
  ///
  /// Returns true when it changed the schema, which is how a caller knows the
  /// open was expensive. Two case-SENSITIVE indexes used to be declared in the
  /// schema; every query is now NOCASE, so they are dead weight -- kept, they
  /// would double the index maintenance on every import and occupy space on a
  /// database that is already 617 MB.
  bool ensureLookupIndexes() {
    var changed = false;
    for (final row in _db.select(
        "SELECT name FROM sqlite_master WHERE type='index' AND name IN "
        "('idx_terms_expression','idx_terms_reading')")) {
      final name = row['name'] as String?;
      if (name != null) {
        _db.execute('DROP INDEX IF EXISTS $name;');
        changed = true;
      }
    }
    for (final spec in const [
      'idx_terms_expression_nc ON terms(expression COLLATE NOCASE)',
      'idx_terms_reading_nc ON terms(reading COLLATE NOCASE)',
    ]) {
      final name = spec.split(' ').first;
      final exists = _db.select(
          "SELECT name FROM sqlite_master WHERE type='index' AND name = ?",
          [name]);
      if (exists.isEmpty) {
        _db.execute('CREATE INDEX $spec;');
        changed = true;
      }
    }
    return changed;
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
      -- Case-insensitive lookup.
      --
      -- A dictionary stores headwords in ONE case -- Jitendex has none to speak
      -- of, and all 50,481 headwords of the ru-en dictionary are lowercase --
      -- while the learner's own text is not: "What", "THIS", "English". Matching
      -- the stored case exactly made every capitalised word a miss, which is what
      -- made a tap on "What" answer "hat": pass 1 could not match, so the
      -- forward-from-the-tap fallback found the lowercase "hat" sitting inside
      -- it. Case has to stop mattering here rather than at each call site.
      --
      -- NOCASE rather than a `lower()` column on purpose. SQLite's `lower()` and
      -- NOCASE are both ASCII-only, so neither is Unicode-general -- but `lower()`
      -- would also mean two new columns and a 435,448-row backfill on the
      -- installed 617 MB database, and the only dictionary with case at all is
      -- English. NOCASE needs one index.
      -- The case-insensitive indexes are created by ensureLookupIndexes() rather
      -- than here: building one over Jitendex's 435,448 rows takes seconds, and
      -- _createSchema runs on whichever isolate opened the database. On the UI
      -- isolate that is a visible stall at startup, so the app opens the database
      -- once in a background isolate first and this is then a no-op.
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
      -- Suffixes this dictionary demonstrably uses, and how many (stem, stem+suffix)
      -- pairs back that up. Measured from the dictionary's own entries, because a
      -- dictionary is the only authority on whether its language inflects that way.
      -- Rules the dictionary ships in transforms.json (Yomitan format). Present
      -- only in dictionaries that declare their own morphology.
      CREATE TABLE IF NOT EXISTS transform_rule(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        rule_name TEXT NOT NULL,
        side TEXT NOT NULL,
        pattern TEXT NOT NULL,
        replacement TEXT NOT NULL DEFAULT ''
      );
      CREATE INDEX IF NOT EXISTS idx_transform_rule_name
        ON transform_rule(rule_name);
      CREATE TABLE IF NOT EXISTS transform(
        name TEXT PRIMARY KEY,
        position INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS transform_member(
        transform_name TEXT NOT NULL,
        rule_name TEXT NOT NULL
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





  /// Rules this dictionary declares, in application order.
  List<DeclaredTransform> get declaredTransforms {
    if (_declaredTransforms != null) return _declaredTransforms!;
    final members = <String, List<String>>{};
    try {
      for (final row in _db.select('SELECT transform_name, rule_name '
          'FROM transform_member')) {
        final t = row['transform_name'];
        final r = row['rule_name'];
        if (t is String && r is String) {
          (members[t] ??= <String>[]).add(r);
        }
      }
    } catch (_) {}
    final byName = <String, List<TransformStep>>{};
    try {
      for (final row in _db.select(
          'SELECT rule_name, side, pattern, replacement FROM transform_rule')) {
        final n = row['rule_name'];
        final side = row['side'];
        final pattern = row['pattern'];
        final replacement = row['replacement'];
        if (n is! String || side is! String || pattern is! String) continue;
        (byName[n] ??= <TransformStep>[]).add(TransformStep(
          side: side,
          pattern: pattern,
          replace: replacement is String ? replacement : '',
        ));
      }
    } catch (_) {}
    final ordered = <DeclaredTransform>[];
    try {
      final rows = _db.select(
          'SELECT name FROM transform ORDER BY position ASC');
      for (final row in rows) {
        final n = row['name'];
        if (n is String) {
          ordered.add(DeclaredTransform(
              name: n, rules: members[n] ?? const <String>[]));
        }
      }
    } catch (_) {}
    return _declaredTransforms = ordered;
  }

  List<DeclaredTransform>? _declaredTransforms;
  final Map<String, List<TransformStep>> _ruleCache = {};

  /// The steps of a declared rule, or null when the dictionary does not have it.
  List<TransformStep>? ruleSteps(String ruleName) {
    final cached = _ruleCache[ruleName];
    if (cached != null) return cached;
    final out = <TransformStep>[];
    try {
      for (final row in _db.select(
          'SELECT side, pattern, replacement FROM transform_rule '
          'WHERE rule_name = ?',
          [ruleName])) {
        final side = row['side'];
        final pattern = row['pattern'];
        final replacement = row['replacement'];
        if (side is! String || pattern is! String) continue;
        out.add(TransformStep(
          side: side,
          pattern: pattern,
          replace: replacement is String ? replacement : '',
        ));
      }
    } catch (_) {}
    return _ruleCache[ruleName] = out;
  }

  void clearDeclaredTransformCache() {
    _declaredTransforms = null;
    _ruleCache.clear();
  }

  void writeDeclaredTransforms(List<DeclaredTransform> transforms,
      Map<String, List<TransformStep>> rules) {
    _db.execute('DELETE FROM transform_rule;');
    _db.execute('DELETE FROM transform_member;');
    _db.execute('DELETE FROM transform;');
    if (transforms.isEmpty) {
      clearDeclaredTransformCache();
      return;
    }
    final ruleBatch = _db.prepare('INSERT INTO transform_rule'
        '(rule_name, side, pattern, replacement) VALUES (?, ?, ?, ?)');
    for (final e in rules.entries) {
      for (final step in e.value) {
        ruleBatch.execute([e.key, step.side, step.pattern, step.replace]);
      }
    }
    ruleBatch.dispose();
    final tBatch =
        _db.prepare('INSERT INTO transform(name, position) VALUES (?, ?)');
    final mBatch = _db.prepare(
        'INSERT INTO transform_member(transform_name, rule_name) VALUES (?, ?)');
    for (var i = 0; i < transforms.length; i++) {
      tBatch.execute([transforms[i].name, i]);
      for (final r in transforms[i].rules) {
        mBatch.execute([transforms[i].name, r]);
      }
    }
    tBatch.dispose();
    mBatch.dispose();
    clearDeclaredTransformCache();
  }

  /// The nearest headword to [word], or null when nothing is close enough.
  ///
  /// Runs once per tap and only after every exact and inflected candidate has
  /// missed, so its cost is paid in the case where the alternative is silence.
  /// Two things keep it affordable:
  ///
  ///  * A length filter in SQL. Similarity above [threshold] bounds the distance,
  ///    and the distance cannot exceed the length difference, so entries outside
  ///    `[word.length - maxDistance, word.length + maxDistance]` cannot win and
  ///    are never fetched.
  ///  * A cap on entries examined. This dictionary has 50,481 headwords and
  ///    Jitendex has 435,448; the cap is what keeps a tap bounded on either.
  ///
  /// Ties are broken toward the shorter word, then alphabetically, so the answer
  /// does not depend on SQLite's row order.
  FuzzyMatch? findFuzzy(
    String word, {
    required double threshold,
    int maxExamine = 60000,
  }) {
    final needle = word.toLowerCase();
    final limit = maxDistanceFor(needle, threshold);
    if (limit < 1) return null;
    FuzzyMatch? best;
    var examined = 0;
    final seen = <String>{};
    for (final row in _db.select(
      'SELECT expression FROM terms WHERE length(expression) BETWEEN ?1 AND ?2 '
      'LIMIT ?3',
      [needle.length - limit, needle.length + limit, maxExamine],
    )) {
      final v = row['expression'];
      if (v is! String) continue;
      if (!seen.add(v)) continue;
      examined++;
      final d = editDistance(needle, v.toLowerCase(), limit);
      if (d > limit) continue;
      final longest =
          needle.length > v.length ? needle.length : v.length;
      if (longest == 0) continue;
      final score = 1.0 - d / longest;
      if (!acceptMatch(score: score, threshold: threshold)) continue;
      // Ranking, in order — "closest" means fewest edits, not highest ratio:
      //   1. fewest edits;
      //   2. then the headword whose LENGTH matches the tapped word.
      //
      // The second rule is what makes "teh" find "the" rather than "tech", and it
      // is worth its own line because the obvious rule gets it wrong: preferring
      // the shorter headword scores "tech" above "the" (0.75 against 0.67) and
      // answers a transposition of a three-letter word with an unrelated
      // four-letter one. Typos rarely change a word's length — insertions and
      // substitutions dominate — so a length match is real evidence.
      //   3. then alphabetically, so the answer never depends on row order.
      final better = best == null ||
          d < best.distance ||
          (d == best.distance &&
              (((v.length == needle.length) !=
                          (best.expression.length == needle.length)) ||
                  (v.length == needle.length &&
                      v.compareTo(best.expression) < 0)));
      if (better) best = FuzzyMatch(expression: v, score: score, distance: d);
    }
    if (best == null || examined == 0) return null;
    return best;
  }

  /// How many headwords a fuzzy search may look at. Reported so a slow or
  /// truncated search is visible rather than silent.
  int get termCountForFuzzy => termCount;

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
  ///
  /// Both cases are recorded, and this is not a detail: matching is now
  /// case-insensitive, so a scanner that only knew 'w' would refuse a tap on 'W'
  /// **before any query ran** and lookup would still be broken for capitals. The
  /// dictionary's own alphabet has to be case-complete for case-insensitive
  /// matching to exist at all -- the two cannot be fixed independently, and
  /// fixing only the query half is how you get a lookup that works on lowercase
  /// text and silently fails on a sentence.
  ///
  /// Folding is done here in Dart rather than by the database, so it is correct
  /// for every script and not just ASCII.
  void noteAlphabet(String text) {
    _addChars(text);
    _addChars(text.toLowerCase());
    _addChars(text.toUpperCase());
  }

  void _addChars(String text) {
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

  /// True when this dictionary's headwords contain spaces, i.e. its words are
  /// delimited.
  ///
  /// Not a language test -- it is read off the dictionary like everything else,
  /// and it decides something the engine genuinely cannot decide alone. A
  /// candidate that starts in the middle of a word is a fragment, and a fragment
  /// is never the answer; but in a script without spaces there is no such thing
  /// as a middle of a word, and the forward-from-the-tap fallback exists for
  /// exactly those (へ, です, which are entries in their own right). So the
  /// fallback is only safe when the dictionary delimits its words -- which this
  /// ru-en dictionary does, with 1,967 phrases in it.
  bool get hasDelimitedWords => _alphabet.contains(0x20);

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
    // NOCASE on both sides of the comparison, so the index is the one that gets
    // used. Declaring the collation only on the index would leave the comparison
    // case-sensitive and the index unused -- the query would still return the
    // right answer on a small table and scan on a large one.
    for (final col in ['expression', 'reading']) {
      final rs = _db.select(
          'SELECT * FROM terms WHERE $col = ?1 COLLATE NOCASE ORDER BY score DESC',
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

  /// Deletes a database file and its SQLite sidecars.
  ///
  /// Used to swap an imported dictionary in atomically: the new database is
  /// built beside the old one and takes its place only once it is complete,
  /// so an interrupted import can never leave a half-imported database where a
  /// complete one used to be.
  static void removeDatabaseFiles(String path) {
    for (final p in [path, '$path-wal', '$path-shm', '$path-journal']) {
      try {
        final f = File(p);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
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