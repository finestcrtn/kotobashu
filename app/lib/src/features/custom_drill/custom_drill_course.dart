// A CustomDrill course is a folder of sequential lessons on subtopics of one
// main topic. Lesson N+1 unlocks only after lesson N is completed, and that
// progress is stored with the course so it survives restarts and imports.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../core/stt/language_pair.dart';
import 'custom_drill_resource.dart';

class DrillCourse {
  const DrillCourse({
    required this.id,
    required this.topic,
    required this.level,
    required this.targetLang,
    required this.nativeLang,
    required this.lessonTopics,
    this.completedLessons = const [],
    this.createdAt = 0,
    this.version = 2,
  });

  final int version;
  final String id;
  final String topic;
  final DrillLevel level;
  final String targetLang;
  final String nativeLang;
  final List<String> lessonTopics;

  /// 1-based lesson numbers that have been completed.
  final List<int> completedLessons;
  final int createdAt;

  String courseKey() => courseIdFor(topic, level, targetLang, nativeLang);

  bool matchesPair(LanguagePair pair) =>
      targetLang == pair.target && nativeLang == pair.native_;

  /// Lesson 1 is always open; any later lesson requires the previous one.
  bool isUnlocked(int lessonNumber) =>
      lessonNumber <= 1 || completedLessons.contains(lessonNumber - 1);

  bool isCompleted(int lessonNumber) => completedLessons.contains(lessonNumber);

  int get completedCount => completedLessons.length;
  int get lessonCount => lessonTopics.length;

  DrillCourse copyWith({
    int? version,
    String? id,
    String? topic,
    DrillLevel? level,
    String? targetLang,
    String? nativeLang,
    List<String>? lessonTopics,
    List<int>? completedLessons,
    int? createdAt,
  }) => DrillCourse(
    version: version ?? this.version,
    id: id ?? this.id,
    topic: topic ?? this.topic,
    level: level ?? this.level,
    targetLang: targetLang ?? this.targetLang,
    nativeLang: nativeLang ?? this.nativeLang,
    lessonTopics: lessonTopics ?? this.lessonTopics,
    completedLessons: completedLessons ?? this.completedLessons,
    createdAt: createdAt ?? this.createdAt,
  );

  DrillCourse withCompleted(int lessonNumber) {
    final next = {...completedLessons, lessonNumber}
      ..removeWhere((n) => n < 1 || n > lessonTopics.length);
    return copyWith(completedLessons: [...next]..sort());
  }

  Map<String, dynamic> toJson() => {
    'version': version,
    'id': id,
    'topic': topic,
    'level': level.id,
    'targetLang': targetLang,
    'nativeLang': nativeLang,
    'lessonTopics': lessonTopics,
    'completedLessons': completedLessons,
    'createdAt': createdAt,
  };

  static DrillCourse? tryParse(Object? raw) {
    if (raw is! Map) return null;
    String clean(Object? v) =>
        (v?.toString() ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final topic = clean(raw['topic']);
    final target = clean(raw['targetLang']).toLowerCase();
    final native = clean(raw['nativeLang']).toLowerCase();
    if (topic.isEmpty || target.isEmpty || native.isEmpty) return null;
    final rawTopics = raw['lessonTopics'];
    if (rawTopics is! List) return null;
    final topics = <String>[];
    for (final item in rawTopics) {
      final t = clean(item);
      if (t.isNotEmpty && !topics.contains(t)) topics.add(t);
    }
    if (topics.length < 2) return null;
    final completed = <int>[];
    final rawCompleted = raw['completedLessons'];
    if (rawCompleted is List) {
      for (final item in rawCompleted) {
        final n = item is int ? item : int.tryParse(item?.toString() ?? '');
        if (n != null &&
            n >= 1 &&
            n <= topics.length &&
            !completed.contains(n)) {
          completed.add(n);
        }
      }
    }
    final storedVersion = raw['version'] is int
        ? raw['version'] as int
        : 1;
    final level = DrillLevel.fromId(
      raw['level'],
      legacy: storedVersion < 2,
    );
    return DrillCourse(
      version: storedVersion >= 2 ? storedVersion : 2,
      id: clean(raw['id']).isNotEmpty
          ? clean(raw['id'])
          : courseIdFor(topic, level, target, native),
      topic: topic,
      level: level,
      targetLang: target,
      nativeLang: native,
      lessonTopics: topics,
      completedLessons: [...completed]..sort(),
      createdAt: raw['createdAt'] is int ? raw['createdAt'] as int : 0,
    );
  }
}

/// Stable course id so courses re-created or imported with the same topic and
/// level share their progress instead of duplicating folders.
String courseIdFor(
  String topic,
  DrillLevel level,
  String targetLang,
  String nativeLang,
) {
  final bytes = utf8.encode(
    '$targetLang|$nativeLang|${level.id}|${topic.trim().toLowerCase()}',
  );
  return sha256.convert(bytes).toString().substring(0, 12);
}
