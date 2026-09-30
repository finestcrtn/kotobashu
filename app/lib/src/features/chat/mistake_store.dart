// Mistakes store (Phase 13) — every real user mistake the app ever
// corrected, persisted as JSONL (one object per line).
//
// Saved by the APP after a successful LLM-D correction (never by the LLM).
// File: `references/mistakes_log.jsonl` (the legacy `mistakes.md` auto-bullets
// are a different, untouched system). Dedup: same original → bump count,
// refresh corrected/explanation/timestamp.
library;

import 'dart:convert';
import 'dart:io';

/// One banked mistake.
class MistakeEntry {
  const MistakeEntry({
    required this.original,
    required this.corrected,
    required this.explanations,
    required this.timestamp,
    this.count = 1,
    this.id,
    this.pair,
  });

  final String original;
  final String corrected;
  final String explanations; // joined with \n for multiple
  final int timestamp; // unix ms of last occurrence
  final int count;
  final String? id;

  /// The language pair this mistake was made in, as `target-native`.
  ///
  /// Phase 21 Stage 6. Chosen over a mistake bank per pair because it keeps
  /// every existing record: the JSONL file, its format and its history are all
  /// untouched, and a record from before this field simply has no pair.
  ///
  /// This is load-bearing, not bookkeeping. `original` is the DEDUP KEY, and
  /// "私は学校に行きます" means something different in a Russian lesson than in a
  /// Japanese one only by coincidence — but a shared key across pairs means a
  /// Russian correction and a Japanese correction of the same string merge into
  /// one card with two unrelated explanations. The key is now (pair, original).
  ///
  /// Null means "recorded before pairs existed", and such a record is SHOWN for
  /// every pair rather than hidden from all but one. A user's existing history
  /// vanishing on upgrade would be a far worse failure than a Japanese card
  /// showing up while they are studying Russian.
  final String? pair;

  MistakeEntry bumped(String corrected, String explanations, int timestamp) =>
      MistakeEntry(
        original: original,
        corrected: corrected,
        explanations: explanations,
        timestamp: timestamp,
        count: count + 1,
        id: id,
        pair: pair,
      );

  /// Whether this record belongs on [activePair]'s list. A record with no pair
  /// predates the setting and belongs on every list.
  bool belongsTo(String? activePair) =>
      pair == null || activePair == null || pair == activePair;

  /// Null fields are OMITTED rather than written as null.
  ///
  /// Most records in this file predate `pair`, and would otherwise all gain a
  /// `"pair":null` they do not have a value for. The same goes for `id`.
  /// Reading is unaffected either way — `raw['pair'] is String` is false for
  /// both a missing key and a null one — so this is purely about not lying in
  /// the file about what is known.
  Map<String, dynamic> toJson() => {
        'original': original,
        'corrected': corrected,
        'explanations': explanations,
        'timestamp': timestamp,
        'count': count,
        if (id != null) 'id': id,
        if (pair != null) 'pair': pair,
      };

  static MistakeEntry? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final original = raw['original'];
    final corrected = raw['corrected'];
    if (original is! String ||
        original.trim().isEmpty ||
        corrected is! String ||
        corrected.trim().isEmpty) {
      return null;
    }
    final explanations = raw['explanations'] ?? raw['explanation'];
    final timestamp = raw['timestamp'];
    final count = raw['count'];
    return MistakeEntry(
      original: original,
      corrected: corrected,
      explanations: switch (explanations) {
        final String s => s,
        final List<Object?> l => l.map((e) => '$e').join('\n'),
        _ => '',
      },
      timestamp: timestamp is int ? timestamp : 0,
      count: count is int && count > 0 ? count : 1,
      id: raw['id'] as String?,
      // Absent on every record written before Phase 21, which is all of them.
      pair: (raw['pair'] is String && (raw['pair']! as String).trim().isNotEmpty)
          ? (raw['pair']! as String).trim()
          : null,
    );
  }
}

class MistakeStore {
  /// When [inMemory] is true, [load]/persist are no-ops (for widget tests:
  /// `testWidgets` bodies run in a FakeAsync zone where real file IO never
  /// completes — use in-memory stores there, real paths only in `test()` or
  /// app code).
  MistakeStore(this.path, {this.inMemory = false});

  final String path;
  final bool inMemory;
  final List<MistakeEntry> _entries = [];

  List<MistakeEntry> get entries => List.unmodifiable(_entries);

  /// Entries for [activePair], newest first. Untagged records are included for
  /// every pair — see [MistakeEntry.belongsTo] for why.
  List<MistakeEntry> entriesFor(String? activePair) =>
      List.unmodifiable(_entries.where((e) => e.belongsTo(activePair)));

  /// Returns all cards (including those with count > 1 expanded)
  List<MistakeEntry> allCards() {
    final all = <MistakeEntry>[];
    for (final e in _entries) {
      for (var i = 0; i < e.count; i++) {
        all.add(MistakeEntry(
          original: e.original,
          corrected: e.corrected,
          explanations: e.explanations,
          timestamp: e.timestamp,
          count: 1,
          id: e.id,
        ));
      }
    }
    return all;
  }

  int get totalCount => _entries.fold(0, (n, e) => n + e.count);

  /// Total occurrences for [activePair]. Matches [entriesFor], so the summary
  /// line and the list can never disagree about what is being shown.
  int totalCountFor(String? activePair) =>
      entriesFor(activePair).fold(0, (n, e) => n + e.count);

  /// Loads persisted entries; malformed lines are skipped, never fatal.
  Future<void> load() async {
    _entries.clear();
    if (inMemory) return;
    final file = File(path);
    if (!await file.exists()) return;
    try {
      for (final line in await file.readAsLines()) {
        final t = line.trim();
        if (t.isEmpty) continue;
        try {
          final e = MistakeEntry.tryParse(jsonDecode(t));
          if (e != null) _entries.add(e);
        } catch (_) {}
      }
    } catch (_) {}
    _entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  Future<void> _persist() async {
    if (inMemory) return;
    final file = File(path);
    await file.parent.create(recursive: true);
    final sb = StringBuffer();
    for (final e in _entries) {
      sb.writeln(jsonEncode(e.toJson()));
    }
    await file.writeAsString(sb.toString());
  }

  /// Adds a mistake or bumps the existing entry with the same original.
  /// Returns the stored entry.
  Future<MistakeEntry> addOrBump({
    required String original,
    required String corrected,
    required String explanations,
    int? timestamp,
    String? pair,
  }) async {
    final now = timestamp ?? DateTime.now().millisecondsSinceEpoch;
    // The dedup key is (pair, original), not original. Keying on original alone
    // merges a Russian and a Japanese correction of the same string into one
    // card carrying both explanations, which is worse than having two cards.
    // An untagged existing record still matches an untagged new one, so old
    // behaviour is preserved exactly for records that predate the field.
    final idx = _entries.indexWhere(
        (e) => e.original == original && (pair == null || e.pair == pair));
    late final MistakeEntry stored;
    if (idx >= 0) {
      stored = _entries[idx].bumped(corrected, explanations, now);
      _entries[idx] = stored;
    } else {
      stored = MistakeEntry(
        original: original,
        corrected: corrected,
        explanations: explanations,
        timestamp: now,
        pair: pair,
      );
      _entries.add(stored);
    }
    _entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    await _persist();
    return stored;
  }

  /// Deletes the record with this [original] in [pair], or the untagged record
  /// when [pair] is null. Same scoping as [addOrBump], so a delete cannot remove
  /// a different pair's card.
  Future<void> delete(String original, {String? pair}) async {
    _entries.removeWhere(
        (e) => e.original == original && (pair == null || e.pair == pair));
    await _persist();
  }

  Future<void> clear() async {
    _entries.clear();
    await _persist();
  }
}
