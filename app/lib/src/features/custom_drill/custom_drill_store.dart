// Local cache for generated CustomDrill resources. One JSON file per
// pair + level + topic, written atomically. Premade resources stay bundled as
// assets and are not copied here.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/stt/language_pair.dart';
import 'custom_drill_course.dart';
import 'custom_drill_resource.dart';
import 'custom_drill_resume.dart';

/// Per-word drill history for "Learn from cards": which deck words were used
/// in past runs and which were missed in a drills lesson.
class DrillCardStat {
  const DrillCardStat({
    this.used = 0,
    this.lastUsedMs = 0,
    this.missed = 0,
    this.lastMissedMs = 0,
    this.needsReview = false,
  });

  final int used;
  final int lastUsedMs;
  final int missed;
  final int lastMissedMs;
  final bool needsReview;

  DrillCardStat copyWith({
    int? used,
    int? lastUsedMs,
    int? missed,
    int? lastMissedMs,
    bool? needsReview,
  }) => DrillCardStat(
    used: used ?? this.used,
    lastUsedMs: lastUsedMs ?? this.lastUsedMs,
    missed: missed ?? this.missed,
    lastMissedMs: lastMissedMs ?? this.lastMissedMs,
    needsReview: needsReview ?? this.needsReview,
  );

  Map<String, dynamic> toJson() => {
    'used': used,
    'lastUsedMs': lastUsedMs,
    'missed': missed,
    'lastMissedMs': lastMissedMs,
    'needsReview': needsReview,
  };

  static DrillCardStat fromJson(Object? raw) {
    if (raw is! Map) return const DrillCardStat();
    int asInt(Object? v) => v is int ? v : (v is num ? v.toInt() : 0);
    return DrillCardStat(
      used: asInt(raw['used']),
      lastUsedMs: asInt(raw['lastUsedMs']),
      missed: asInt(raw['missed']),
      lastMissedMs: asInt(raw['lastMissedMs']),
      needsReview: raw['needsReview'] == true,
    );
  }
}

String drillCardStatKey(LanguagePair pair, String word) =>
    '${pair.target}-${pair.native_}|${word.trim().toLowerCase()}';

/// Orders deck cards for "Learn from cards": previously missed words first,
/// then never-used words, then the least-recently-used ones. Keeping this pure
/// makes the rotation easy to pin with tests.
List<T> orderCardsForRotation<T>({
  required List<T> items,
  required Map<String, DrillCardStat> stats,
  required String Function(T) keyOf,
}) {
  final indexed = [
    for (var i = 0; i < items.length; i++) (index: i, item: items[i]),
  ];
  int rank(DrillCardStat? s) {
    if (s?.needsReview == true) return 0;
    if ((s?.used ?? 0) == 0) return 1;
    return 2;
  }

  indexed.sort((a, b) {
    final sa = stats[keyOf(a.item)];
    final sb = stats[keyOf(b.item)];
    final ra = rank(sa);
    final rb = rank(sb);
    if (ra != rb) return ra.compareTo(rb);
    if (ra == 0) {
      final missedCmp = (sb?.missed ?? 0).compareTo(sa?.missed ?? 0);
      if (missedCmp != 0) return missedCmp;
      final lastCmp = (sb?.lastMissedMs ?? 0).compareTo(sa?.lastMissedMs ?? 0);
      if (lastCmp != 0) return lastCmp;
    } else if (ra == 2) {
      final lastCmp = (sa?.lastUsedMs ?? 0).compareTo(sb?.lastUsedMs ?? 0);
      if (lastCmp != 0) return lastCmp;
    }
    return a.index.compareTo(b.index);
  });
  return [for (final e in indexed) e.item];
}

List<T> pickCardsForRotation<T>({
  required List<T> items,
  required Map<String, DrillCardStat> stats,
  required String Function(T) keyOf,
  required int limit,
}) => orderCardsForRotation(
  items: items,
  stats: stats,
  keyOf: keyOf,
).take(limit).toList();

class CustomDrillStore {
  CustomDrillStore(String storageRoot)
    : _dir = Directory(p.join(storageRoot, 'custom_drill', 'resources'));

  final Directory _dir;
  Map<String, DrillCardStat> _cardStats = {};
  bool _cardStatsLoaded = false;

  File get _cardStatsFile => File(p.join(_dir.parent.path, 'card_stats.json'));
  Directory get _coursesDir => Directory(p.join(_dir.parent.path, 'courses'));
  File get _resumeFile => File(p.join(_dir.parent.path, 'resume.json'));

  void _ensureDir() {
    if (!_dir.existsSync()) _dir.createSync(recursive: true);
  }

  void _writeAtomic(File dest, String content) {
    final parent = dest.parent;
    if (!parent.existsSync()) parent.createSync(recursive: true);
    final tmp = File('${dest.path}.tmp');
    tmp.writeAsStringSync(content, flush: true);
    if (dest.existsSync()) dest.deleteSync();
    tmp.renameSync(dest.path);
  }

  String filePathFor(DrillResource resource) {
    final topic = resource.topic.trim().toLowerCase();
    final slug = topic
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final shortSlug = slug.length > 32 ? slug.substring(0, 32) : slug;
    // Standalone lessons keep the legacy hash so existing caches are reused.
    final identity = resource.courseId.isEmpty
        ? topic
        : '${resource.courseId}|$topic';
    final hash = sha256
        .convert(utf8.encode(identity))
        .toString()
        .substring(0, 8);
    final coursePrefix = resource.courseId.isEmpty
        ? ''
        : '${resource.courseId}_';
    // Grammar and vocabulary lessons can share a topic name; keep them in
    // separate cache files (vocabulary filenames stay unchanged for compat).
    final modePrefix = resource.mode == DrillMode.grammar ? 'grammar_' : '';
    final roundSuffix = resource.round > 1 ? '_r${resource.round}' : '';
    final name =
        '${resource.targetLang}-${resource.nativeLang}_'
        '${modePrefix}${resource.level.id}_$coursePrefix'
        '${shortSlug.isEmpty ? 'topic' : shortSlug}_'
        '$hash$roundSuffix.json';
    return p.join(_dir.path, name);
  }

  /// Synchronous filesystem I/O kept inside async API so Flutter widget tests
  /// (fake async) and the app both complete without runAsync.
  Future<void> saveGenerated(DrillResource resource) async {
    _ensureDir();
    _writeAtomic(File(filePathFor(resource)), jsonEncode(resource.toJson()));
  }

  /// Every cached generated resource, newest-saved first. Malformed files are
  /// skipped rather than breaking the lessons screen.
  Future<List<DrillResource>> loadGenerated({LanguagePair? pair}) async {
    if (!_dir.existsSync()) return [];
    final entries = <({DrillResource resource, DateTime modified})>[];
    for (final entity in _dir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final decoded = jsonDecode(entity.readAsStringSync());
        final parsed = DrillResource.tryParse(decoded);
        if (parsed == null) continue;
        if (pair != null && !parsed.matchesPair(pair)) continue;
        final modified = entity.lastModifiedSync();
        // Migrate old level ids (easy/normal) to the renamed levels so
        // delete/mark-completed continue to find the same file.
        try {
          final expected = File(filePathFor(parsed));
          if (expected.path != entity.path && !expected.existsSync()) {
            expected.parent.createSync(recursive: true);
            entity.renameSync(expected.path);
          }
        } catch (_) {}
        entries.add((resource: parsed, modified: modified));
      } catch (_) {
        // Skip a corrupt cache file; the user can generate it again.
      }
    }
    entries.sort((a, b) => b.modified.compareTo(a.modified));
    return [for (final e in entries) e.resource];
  }

  Future<void> deleteGenerated(DrillResource resource) async {
    final file = File(filePathFor(resource));
    if (file.existsSync()) file.deleteSync();
  }

  Future<void> markCompleted(DrillResource resource) async {
    await saveGenerated(resource.copyWith(completed: true));
  }

  /// Removes every cached round of one topic+level+mode+pair.
  Future<void> deleteTopic(
    LanguagePair pair,
    DrillLevel level,
    String topic, {
    DrillMode mode = DrillMode.vocabulary,
  }) async {
    if (!_dir.existsSync()) return;
    for (final entity in _dir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final parsed = DrillResource.tryParse(
          jsonDecode(entity.readAsStringSync()),
        );
        if (parsed == null) continue;
        if (!parsed.matchesPair(pair) ||
            parsed.mode != mode ||
            parsed.level != level ||
            parsed.topic.toLowerCase() != topic.trim().toLowerCase()) {
          continue;
        }
        entity.deleteSync();
      } catch (_) {}
    }
  }

  Future<Map<String, DrillCardStat>> loadCardStats() async {
    if (_cardStatsLoaded) return Map.unmodifiable(_cardStats);
    _cardStatsLoaded = true;
    try {
      if (_cardStatsFile.existsSync()) {
        final decoded = jsonDecode(_cardStatsFile.readAsStringSync());
        if (decoded is Map && decoded['words'] is Map) {
          final words = decoded['words'] as Map;
          _cardStats = {
            for (final e in words.entries)
              e.key.toString(): DrillCardStat.fromJson(e.value),
          };
        }
      }
    } catch (_) {
      _cardStats = {};
    }
    return Map.unmodifiable(_cardStats);
  }

  void _saveCardStats() {
    final parent = _cardStatsFile.parent;
    if (!parent.existsSync()) parent.createSync(recursive: true);
    final tmp = File('${_cardStatsFile.path}.tmp');
    tmp.writeAsStringSync(
      jsonEncode({
        'words': {for (final e in _cardStats.entries) e.key: e.value.toJson()},
      }),
      flush: true,
    );
    if (_cardStatsFile.existsSync()) _cardStatsFile.deleteSync();
    tmp.renameSync(_cardStatsFile.path);
  }

  /// Marks [words] as used by a new cards lesson and clears their previous
  /// "needs review" flag (a miss in the new lesson sets it again).
  Future<void> markCardsUsed(
    LanguagePair pair,
    Iterable<String> words, {
    int? nowMs,
  }) async {
    await loadCardStats();
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    for (final word in words) {
      final key = drillCardStatKey(pair, word);
      final old = _cardStats[key] ?? const DrillCardStat();
      _cardStats[key] = old.copyWith(
        used: old.used + 1,
        lastUsedMs: now,
        needsReview: false,
      );
    }
    _saveCardStats();
  }

  /// Records a wrong answer in a drills lesson so the word is prioritized in
  /// the next "Learn from cards" run.
  Future<void> markCardMissed(
    LanguagePair pair,
    String word, {
    int? nowMs,
  }) async {
    await loadCardStats();
    final key = drillCardStatKey(pair, word);
    final old = _cardStats[key] ?? const DrillCardStat();
    _cardStats[key] = old.copyWith(
      missed: old.missed + 1,
      lastMissedMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      needsReview: true,
    );
    _saveCardStats();
  }

  // --------------------------------------------------------------- courses

  Future<List<DrillCourse>> loadCourses({LanguagePair? pair}) async {
    if (!_coursesDir.existsSync()) return [];
    final out = <DrillCourse>[];
    for (final entity in _coursesDir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final course = DrillCourse.tryParse(
          jsonDecode(entity.readAsStringSync()),
        );
        if (course == null) continue;
        if (pair != null && !course.matchesPair(pair)) continue;
        out.add(course);
      } catch (_) {}
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  Future<void> saveCourse(DrillCourse course) async {
    _writeAtomic(
      File(p.join(_coursesDir.path, '${course.id}.json')),
      jsonEncode(course.toJson()),
    );
  }

  Future<List<DrillResource>> loadCourseLessons(String courseId) async {
    final all = await loadGenerated();
    final lessons = all.where((r) => r.courseId == courseId).toList()
      ..sort((a, b) => a.round.compareTo(b.round));
    return lessons;
  }

  Future<void> deleteCourse(String courseId) async {
    final meta = File(p.join(_coursesDir.path, '$courseId.json'));
    if (meta.existsSync()) meta.deleteSync();
    final lessons = await loadCourseLessons(courseId);
    for (final lesson in lessons) {
      final file = File(filePathFor(lesson));
      if (file.existsSync()) file.deleteSync();
    }
  }

  // --------------------------------------------------------------- resume

  Future<DrillResumeState?> loadResume() async {
    try {
      if (!_resumeFile.existsSync()) return null;
      return DrillResumeState.tryParse(
        jsonDecode(_resumeFile.readAsStringSync()),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveResume(DrillResumeState state) async {
    _writeAtomic(_resumeFile, jsonEncode(state.toJson()));
  }

  Future<void> clearResume() async {
    try {
      if (_resumeFile.existsSync()) _resumeFile.deleteSync();
    } catch (_) {}
  }
}
