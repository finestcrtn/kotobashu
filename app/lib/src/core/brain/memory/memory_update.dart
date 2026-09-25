/// What the AI asked the program to remember, carried in the `[[MEMORY]]`
/// block of a reply. The program (never the model) owns the actual files: it
/// reads this structured request, schema-validates it, merges/dedupes into the
/// user/brain memory files and enforces size caps.
class MemoryUpdate {
  const MemoryUpdate({
    this.user = const {},
    this.learned = const [],
    this.topics = const [],
    this.mistakes = const [],
    this.notes = const [],
  });

  /// Deep-merge fragment for `user.json` (level, preferences, goals, ...).
  final Map<String, dynamic> user;

  /// Things the user has understood/learned → `brain.json#learned`.
  final List<String> learned;

  /// Topics/vocabulary domains practiced → `brain.json#topics`.
  final List<String> topics;

  /// Persistent mistakes the user makes → `brain.json#mistakes`.
  final List<String> mistakes;

  /// Free-form teaching context → `brain.json#notes`.
  final List<String> notes;

  static const empty = MemoryUpdate();

  bool get isEmpty =>
      user.isEmpty &&
      learned.isEmpty &&
      topics.isEmpty &&
      mistakes.isEmpty &&
      notes.isEmpty;

  factory MemoryUpdate.fromJson(Map<String, dynamic> json) {
    List<String> list(String key) {
      final v = json[key];
      if (v is List) return v.whereType<String>().toList();
      return const [];
    }

    return MemoryUpdate(
      user: json['user'] is Map<String, dynamic>
          ? json['user'] as Map<String, dynamic>
          : const {},
      learned: list('learned'),
      topics: list('topics'),
      mistakes: list('mistakes'),
      notes: list('notes'),
    );
  }
}