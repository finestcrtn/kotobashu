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
  });

  final String original;
  final String corrected;
  final String explanations; // joined with \n for multiple
  final int timestamp; // unix ms of last occurrence
  final int count;
  final String? id;

  MistakeEntry bumped(String corrected, String explanations, int timestamp) =>
      MistakeEntry(
        original: original,
        corrected: corrected,
        explanations: explanations,
        timestamp: timestamp,
        count: count + 1,
        id: id,
      );

  Map<String, dynamic> toJson() => {
        'original': original,
        'corrected': corrected,
        'explanations': explanations,
        'timestamp': timestamp,
        'count': count,
        'id': id,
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
  }) async {
    final now = timestamp ?? DateTime.now().millisecondsSinceEpoch;
    final idx = _entries.indexWhere((e) => e.original == original);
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
      );
      _entries.add(stored);
    }
    _entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    await _persist();
    return stored;
  }

  Future<void> delete(String original) async {
    _entries.removeWhere((e) => e.original == original);
    await _persist();
  }

  Future<void> clear() async {
    _entries.clear();
    await _persist();
  }
}
