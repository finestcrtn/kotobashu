// SRS card model (Phase 12) — mirrors Anki's Card trimmed to our needs.
//
// Anki: rslib/src/card/mod.rs:42-107 (CardType, CardQueue, fields)
// We keep one deck (id=1) in v1; deck/config tables are future-proofed.
library;

enum SrsCardState {
  newCard, // CardType::New = 0
  learning, // Learn = 1
  review, // Review = 2
  relearning, // Relearn = 3
}

enum SrsRating { again, hard, good, easy }

/// Cards from the word lookup stay in the normal study deck. "How to say"
/// results are saved as their own review-only category: they are phrases, not
/// words, and must never appear in Study All or in a language's card list.
enum SrsCardCategory {
  vocabulary('vocabulary'),
  howToSay('how_to_say'),

  /// Words learned in a CustomDrill lesson. They are normal scheduled cards
  /// (included in Study All/counts) but can also be isolated by this category.
  customDrill('custom_drill');

  const SrsCardCategory(this.id);
  final String id;

  static SrsCardCategory fromId(String? id) => switch (id) {
    'how_to_say' => SrsCardCategory.howToSay,
    'custom_drill' => SrsCardCategory.customDrill,
    _ => SrsCardCategory.vocabulary,
  };
}

class SrsCard {
  const SrsCard({
    required this.id,
    required this.expression,
    required this.reading,
    required this.glossesJson,
    required this.contextSentence,
    required this.createdAt,
    required this.due,
    required this.state,
    required this.interval,
    required this.ease,
    required this.reps,
    required this.lapses,
    required this.remainingSteps,
    this.deckId = 1,
    this.notes = '',
    this.languageCode = '',
    this.category = SrsCardCategory.vocabulary,
    this.lastRating,
  });

  final int id;
  final String expression;
  final String reading;
  final String glossesJson; // joined glosses or JSON, for display
  final String contextSentence;
  final int createdAt; // unix ms
  final int due; // unix ms (learn/relearn) or days epoch? we use ms uniformly; review due = ms
  final SrsCardState state;
  final int interval; // days (0 for new/learn)
  final double ease; // 1.3.. ~5.0, initial 2.5
  final int reps;
  final int lapses;
  final int remainingSteps; // for learning/relearning
  final int deckId;

  /// Free-form, user-authored notes. Stored in the `custom_data` column.
  ///
  /// This is deliberately separate from the dictionary data a card was created
  /// from: editing a card must never write back into the lookup cache, and a
  /// note is the user's own text, not a translation we can regenerate.
  final String notes;

  /// ISO-639-1 code of the language this card's word is in, captured from the
  /// active pair when the card is added. Empty for cards made by older app
  /// versions — those cards deliberately get no speaker button, because there
  /// is no reliable language to speak them in.
  final String languageCode;

  final SrsCardCategory category;

  /// Last rating chosen in the SRS study screen (again/hard/good/easy), or
  /// null for a new/never-rated card. CustomDrill's "Learn from cards" uses
  /// this to let the learner pick Again/Hard/Good/Easy word groups.
  final SrsRating? lastRating;

  SrsCard copyWith({
    int? id,
    String? expression,
    String? reading,
    String? glossesJson,
    String? contextSentence,
    int? createdAt,
    int? due,
    SrsCardState? state,
    int? interval,
    double? ease,
    int? reps,
    int? lapses,
    int? remainingSteps,
    int? deckId,
    String? notes,
    String? languageCode,
    SrsCardCategory? category,
    SrsRating? lastRating,
  }) => SrsCard(
    id: id ?? this.id,
    expression: expression ?? this.expression,
    reading: reading ?? this.reading,
    glossesJson: glossesJson ?? this.glossesJson,
    contextSentence: contextSentence ?? this.contextSentence,
    createdAt: createdAt ?? this.createdAt,
    due: due ?? this.due,
    state: state ?? this.state,
    interval: interval ?? this.interval,
    ease: ease ?? this.ease,
    reps: reps ?? this.reps,
    lapses: lapses ?? this.lapses,
    remainingSteps: remainingSteps ?? this.remainingSteps,
    deckId: deckId ?? this.deckId,
    notes: notes ?? this.notes,
    languageCode: languageCode ?? this.languageCode,
    category: category ?? this.category,
    lastRating: lastRating ?? this.lastRating,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'expression': expression,
    'reading': reading,
    'glosses_json': glossesJson,
    'context_sentence': contextSentence,
    'created_at': createdAt,
    'due': due,
    'state': state.index,
    'interval_days': interval,
    'ease': ease,
    'reps': reps,
    'lapses': lapses,
    'remaining_steps': remainingSteps,
    'deck_id': deckId,
    'language_code': languageCode,
    'custom_data': notes,
    'category': category.id,
    'last_rating': lastRating?.index,
  };

  static SrsCard fromRow(Map<String, Object?> row) => SrsCard(
    id: row['id'] as int,
    expression: row['expression'] as String,
    reading: row['reading'] as String,
    glossesJson: row['glosses_json'] as String,
    contextSentence: row['context_sentence'] as String,
    createdAt: row['created_at'] as int,
    due: row['due'] as int,
    state: SrsCardState.values[row['state'] as int],
    interval: row['interval_days'] as int,
    ease: (row['ease'] as num).toDouble(),
    reps: row['reps'] as int,
    lapses: row['lapses'] as int,
    remainingSteps: row['remaining_steps'] as int,
    deckId: row['deck_id'] as int,
    languageCode: (row['language_code'] as String?) ?? '',
    notes: (row['custom_data'] as String?) ?? '',
    category: SrsCardCategory.fromId(row['category'] as String?),
    lastRating: _ratingFromRow(row['last_rating']),
  );

  static SrsRating? _ratingFromRow(Object? raw) {
    if (raw is! int || raw < 0 || raw >= SrsRating.values.length) return null;
    return SrsRating.values[raw];
  }
}
