// SQLite store for SRS cards (Phase 12).
// Uses sqlite3 dart:ffi — same dep as dictionary_store, WAL mode.
library;

import 'package:sqlite3/sqlite3.dart';

import 'srs_card.dart';

class SrsStore {
  SrsStore._(this._db);
  final Database _db;

  static SrsStore open(String path) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode = WAL;');
    db.execute('PRAGMA synchronous = NORMAL;');
    _createSchema(db);
    _ensureLanguageColumn(db);
    _ensureCategoryColumn(db);
    _ensureLastRatingColumn(db);
    return SrsStore._(db);
  }

  /// Older installs already have a cards table WITHOUT language_code, and
  /// CREATE TABLE IF NOT EXISTS never adds a column to an existing file. Add it
  /// in place so those decks keep every card and simply have no speaker button
  /// until the user makes a new card.
  static void _ensureLanguageColumn(Database db) {
    final columns = db.select('PRAGMA table_info(cards)');
    if (columns.any((c) => c['name'] == 'language_code')) return;
    db.execute(
      "ALTER TABLE cards ADD COLUMN language_code TEXT NOT NULL DEFAULT ''",
    );
  }

  /// "How to say" cards live in their own review-only category. Older decks
  /// have no column, so add it in place with the normal vocabulary default.
  static void _ensureCategoryColumn(Database db) {
    final columns = db.select('PRAGMA table_info(cards)');
    if (columns.any((c) => c['name'] == 'category')) return;
    db.execute(
      "ALTER TABLE cards ADD COLUMN category TEXT NOT NULL DEFAULT 'vocabulary'",
    );
  }

  /// Last chosen SRS rating (0..3) or NULL when never rated. Needed by
  /// CustomDrill's "Learn from cards" filters (Again/Hard/Good/Easy).
  static void _ensureLastRatingColumn(Database db) {
    final columns = db.select('PRAGMA table_info(cards)');
    if (columns.any((c) => c['name'] == 'last_rating')) return;
    db.execute('ALTER TABLE cards ADD COLUMN last_rating INTEGER');
  }

  static void _createSchema(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS decks(
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS deck_config(
        id INTEGER PRIMARY KEY CHECK (id = 1),
        new_per_day INTEGER NOT NULL DEFAULT 20,
        reviews_per_day INTEGER NOT NULL DEFAULT 200,
        learn_steps TEXT NOT NULL DEFAULT '[1,10]',
        relearn_steps TEXT NOT NULL DEFAULT '[10]',
        graduating_good INTEGER NOT NULL DEFAULT 1,
        graduating_easy INTEGER NOT NULL DEFAULT 4,
        initial_ease REAL NOT NULL DEFAULT 2.5,
        easy_multiplier REAL NOT NULL DEFAULT 1.3,
        hard_multiplier REAL NOT NULL DEFAULT 1.2,
        lapse_multiplier REAL NOT NULL DEFAULT 0.0,
        interval_multiplier REAL NOT NULL DEFAULT 1.0,
        maximum_interval INTEGER NOT NULL DEFAULT 36500,
        minimum_lapse INTEGER NOT NULL DEFAULT 1,
        leech_threshold INTEGER NOT NULL DEFAULT 8
      );
      CREATE TABLE IF NOT EXISTS cards(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expression TEXT NOT NULL,
        reading TEXT NOT NULL,
        glosses_json TEXT NOT NULL DEFAULT '',
        context_sentence TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        due INTEGER NOT NULL,
        state INTEGER NOT NULL DEFAULT 0,
        interval_days INTEGER NOT NULL DEFAULT 0,
        ease REAL NOT NULL DEFAULT 2.5,
        reps INTEGER NOT NULL DEFAULT 0,
        lapses INTEGER NOT NULL DEFAULT 0,
        remaining_steps INTEGER NOT NULL DEFAULT 0,
        deck_id INTEGER NOT NULL DEFAULT 1,
        language_code TEXT NOT NULL DEFAULT '',
        custom_data TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT 'vocabulary',
        last_rating INTEGER
      );
      CREATE INDEX IF NOT EXISTS idx_cards_due ON cards(due);
      CREATE INDEX IF NOT EXISTS idx_cards_state ON cards(state);
      CREATE INDEX IF NOT EXISTS idx_cards_expression ON cards(expression);
    ''');
    // seed default deck + config if missing
    final hasDeck =
        db.select('SELECT COUNT(*) as n FROM decks').first['n'] as int;
    if (hasDeck == 0) {
      db.execute("INSERT INTO decks(id, name) VALUES (1, 'Default')");
    }
    final hasCfg =
        db.select('SELECT COUNT(*) as n FROM deck_config').first['n'] as int;
    if (hasCfg == 0) {
      db.execute('INSERT INTO deck_config(id) VALUES (1)');
    }
  }

  int insertCard({
    required String expression,
    required String reading,
    required String glossesJson,
    required String contextSentence,
    required int nowMs,
    String notes = '',
    String? languageCode,
    SrsCardCategory category = SrsCardCategory.vocabulary,
  }) {
    final stmt = _db.prepare(
      'INSERT INTO cards(expression, reading, glosses_json, context_sentence, created_at, due, state, interval_days, ease, reps, lapses, remaining_steps, deck_id, language_code, custom_data, category) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
    );
    try {
      // new card: due = now (available immediately), state=new, remaining = learnSteps.length
      // For now use 2 steps (1,10) -> remaining 2
      stmt.execute([
        expression,
        reading,
        glossesJson,
        contextSentence,
        nowMs,
        nowMs,
        SrsCardState.newCard.index,
        0,
        2.5,
        0,
        0,
        2,
        1,
        languageCode ?? '',
        notes,
        category.id,
      ]);
      return _db.lastInsertRowId;
    } finally {
      stmt.dispose();
    }
  }

  /// Language codes actually present in the deck, for "Study single language".
  /// Old cards (no code) are deliberately absent: they cannot be spoken, and
  /// they still appear in Study All.
  List<String> distinctLanguageCodes() {
    final rs = _db.select(
      "SELECT DISTINCT language_code AS code FROM cards "
      "WHERE language_code <> '' AND category <> '${SrsCardCategory.howToSay.id}' "
      'ORDER BY language_code',
    );
    return rs.map((r) => r['code'] as String).toList();
  }

  SrsCard? findByExpression(String expression) {
    final rs = _db.select(
      "SELECT * FROM cards WHERE expression = ? AND category <> '${SrsCardCategory.howToSay.id}' LIMIT 1",
      [expression],
    );
    if (rs.isEmpty) return null;
    return SrsCard.fromRow(rs.first);
  }

  /// Phrases saved by "How to say" are deduplicated within their own category
  /// so the same phrase can also exist as a normal vocabulary card.
  SrsCard? findByExpressionAndCategory(
    String expression,
    SrsCardCategory category,
  ) {
    final rs = _db.select(
      'SELECT * FROM cards WHERE expression = ? AND category = ? LIMIT 1',
      [expression, category.id],
    );
    return rs.isEmpty ? null : SrsCard.fromRow(rs.first);
  }

  /// Fetch one card by id — used by the editor after an insert to show the
  /// freshly created card in the UI without guessing its schedule fields.
  SrsCard? cardById(int id) {
    final rs = _db.select('SELECT * FROM cards WHERE id = ? LIMIT 1', [id]);
    return rs.isEmpty ? null : SrsCard.fromRow(rs.first);
  }

  List<SrsCard> allCards() {
    final rs = _db.select(
      "SELECT * FROM cards WHERE category <> '${SrsCardCategory.howToSay.id}' "
      'ORDER BY created_at DESC',
    );
    return rs.map((r) => SrsCard.fromRow(r)).toList();
  }

  /// Cards in one category, optionally only one target language. Unlike the
  /// general queries this also works for review-only categories like howToSay.
  List<SrsCard> cardsByCategory(
    SrsCardCategory category, {
    String? languageCode,
  }) {
    final args = <Object?>[category.id];
    var where = 'category = ?';
    if (languageCode != null && languageCode.isNotEmpty) {
      where += ' AND language_code = ?';
      args.add(languageCode);
    }
    final rs = _db.select(
      'SELECT * FROM cards WHERE $where ORDER BY created_at DESC',
      args,
    );
    return rs.map((r) => SrsCard.fromRow(r)).toList();
  }

  /// Cards due for review/learn (due <= now) — excludes new? new also due==now, so they appear too.
  /// Caller splits by state.
  List<SrsCard> dueCards(
    int nowMs, {
    int limit = 200,
    SrsCardCategory? category,
  }) {
    final args = <Object?>[nowMs, SrsCardState.newCard.index];
    var where =
        'due <= ? AND state != ? '
        "AND category <> '${SrsCardCategory.howToSay.id}'";
    if (category != null) {
      where += ' AND category = ?';
      args.add(category.id);
    }
    args.add(limit);
    final rs = _db.select(
      'SELECT * FROM cards WHERE $where '
      'ORDER BY due ASC, id ASC LIMIT ?',
      args,
    );
    return rs.map((r) => SrsCard.fromRow(r)).toList();
  }

  List<SrsCard> dueReviewCards(
    int nowMs, {
    int limit = 200,
    SrsCardCategory? category,
  }) {
    final args = <Object?>[nowMs, SrsCardState.review.index];
    var where =
        'due <= ? AND state = ? '
        "AND category <> '${SrsCardCategory.howToSay.id}'";
    if (category != null) {
      where += ' AND category = ?';
      args.add(category.id);
    }
    args.add(limit);
    final rs = _db.select(
      'SELECT * FROM cards WHERE $where '
      'ORDER BY due ASC, id ASC LIMIT ?',
      args,
    );
    return rs.map((r) => SrsCard.fromRow(r)).toList();
  }

  List<SrsCard> learnCards({int limit = 200, SrsCardCategory? category}) {
    final args = <Object?>[
      SrsCardState.learning.index,
      SrsCardState.relearning.index,
    ];
    var where =
        'state IN (?,?) '
        "AND category <> '${SrsCardCategory.howToSay.id}'";
    if (category != null) {
      where += ' AND category = ?';
      args.add(category.id);
    }
    args.add(limit);
    final rs = _db.select(
      'SELECT * FROM cards WHERE $where '
      'ORDER BY due ASC, id ASC LIMIT ?',
      args,
    );
    return rs.map((r) => SrsCard.fromRow(r)).toList();
  }

  List<SrsCard> newCards({int limit = 20, SrsCardCategory? category}) {
    final args = <Object?>[SrsCardState.newCard.index];
    var where =
        'state = ? '
        "AND category <> '${SrsCardCategory.howToSay.id}'";
    if (category != null) {
      where += ' AND category = ?';
      args.add(category.id);
    }
    args.add(limit);
    final rs = _db.select(
      'SELECT * FROM cards WHERE $where '
      'ORDER BY created_at ASC, id ASC LIMIT ?',
      args,
    );
    return rs.map((r) => SrsCard.fromRow(r)).toList();
  }

  /// Counts: new / learn / due (review+relearning)
  ({int newCount, int learnCount, int dueCount}) counts(int nowMs) {
    final newN =
        _db.select(
              "SELECT COUNT(*) as n FROM cards WHERE state = ? AND category <> '${SrsCardCategory.howToSay.id}'",
              [SrsCardState.newCard.index],
            ).first['n']
            as int;
    final learnN =
        _db.select(
              "SELECT COUNT(*) as n FROM cards WHERE state IN (?,?) AND category <> '${SrsCardCategory.howToSay.id}'",
              [SrsCardState.learning.index, SrsCardState.relearning.index],
            ).first['n']
            as int;
    final dueN =
        _db.select(
              "SELECT COUNT(*) as n FROM cards WHERE state = ? AND due <= ? AND category <> '${SrsCardCategory.howToSay.id}'",
              [SrsCardState.review.index, nowMs],
            ).first['n']
            as int;
    return (newCount: newN, learnCount: learnN, dueCount: dueN);
  }

  /// Persist a card, including its editable content.
  ///
  /// This used to write ONLY the scheduling columns. An editor that called it
  /// after changing the front or the reading therefore saved successfully and
  /// lost the edit on reload — the worst kind of bug to ship. Content columns
  /// are written here too, and scheduler callers are safe because
  /// `SrsScheduler.answer` preserves content through `copyWith`.
  void updateCard(SrsCard card) {
    _db.execute(
      'UPDATE cards SET expression=?, reading=?, glosses_json=?, context_sentence=?, custom_data=?, language_code=?, due=?, state=?, interval_days=?, ease=?, reps=?, lapses=?, remaining_steps=?, last_rating=? WHERE id=?',
      [
        card.expression,
        card.reading,
        card.glossesJson,
        card.contextSentence,
        card.notes,
        card.languageCode,
        card.due,
        card.state.index,
        card.interval,
        card.ease,
        card.reps,
        card.lapses,
        card.remainingSteps,
        card.lastRating?.index,
        card.id,
      ],
    );
  }

  void deleteCard(int id) {
    _db.execute('DELETE FROM cards WHERE id=?', [id]);
  }

  /// Removes every card. Used by "Reset everything", so a reset leaves no
  /// review schedule behind — a deck surviving a "start fresh" is the kind of
  /// thing that makes the user think the reset did not work.
  void clearAll() {
    _db.execute('DELETE FROM cards');
  }

  int get totalCount {
    final rs = _db.select(
      "SELECT COUNT(*) as n FROM cards WHERE category <> '${SrsCardCategory.howToSay.id}'",
    );
    return rs.first['n'] as int;
  }

  void close() => _db.dispose();
}
