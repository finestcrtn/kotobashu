// Shareable lesson / course bundles. One JSON file can be exported from one
// device and imported by another user; single-resource JSON files are also
// accepted so lessons can be shared individually.
library;

import 'dart:convert';

import '../../core/stt/language_pair.dart';
import 'custom_drill_course.dart';
import 'custom_drill_resource.dart';
import 'custom_drill_store.dart';

const String kDrillShareFormat = 'kotobashu_custom_drill';
const int kDrillShareVersion = 1;

class DrillShareBundle {
  const DrillShareBundle({
    this.version = kDrillShareVersion,
    required this.lessons,
    required this.courses,
  });

  final int version;
  final List<DrillResource> lessons;
  final List<DrillCourse> courses;

  Map<String, dynamic> toJson() => {
    'format': kDrillShareFormat,
    'version': version,
    'lessons': [for (final l in lessons) l.toJson()],
    'courses': [for (final c in courses) c.toJson()],
  };

  String encode() => jsonEncode(toJson());

  static DrillShareBundle? tryParse(Object? decoded) {
    if (decoded is List) {
      final lessons = [for (final item in decoded) DrillResource.tryParse(item)]
          .whereType<DrillResource>()
          .toList();
      return lessons.isEmpty
          ? null
          : DrillShareBundle(lessons: lessons, courses: const []);
    }
    if (decoded is! Map) return null;
    if (decoded['format'] == kDrillShareFormat || decoded['lessons'] is List) {
      final lessons = <DrillResource>[];
      final rawLessons = decoded['lessons'];
      if (rawLessons is List) {
        for (final item in rawLessons) {
          final parsed = DrillResource.tryParse(item);
          if (parsed != null) lessons.add(parsed);
        }
      }
      final courses = <DrillCourse>[];
      final rawCourses = decoded['courses'];
      if (rawCourses is List) {
        for (final item in rawCourses) {
          final parsed = DrillCourse.tryParse(item);
          if (parsed != null) courses.add(parsed);
        }
      }
      if (lessons.isEmpty && courses.isEmpty) return null;
      return DrillShareBundle(
        version: decoded['version'] is int
            ? decoded['version'] as int
            : kDrillShareVersion,
        lessons: lessons,
        courses: courses,
      );
    }
    // A single lesson shared as plain DrillResource JSON.
    final single = DrillResource.tryParse(decoded);
    return single == null
        ? null
        : DrillShareBundle(lessons: [single], courses: const []);
  }

  static DrillShareBundle? decode(String text) {
    try {
      return tryParse(jsonDecode(text));
    } catch (_) {
      return null;
    }
  }
}

/// Exports all lessons (including course lessons) and courses for one pair.
Future<DrillShareBundle> exportForPair(
  CustomDrillStore store,
  LanguagePair pair,
) async {
  final lessons = (await store.loadGenerated())
      .where((r) => r.matchesPair(pair))
      .toList();
  final courses = (await store.loadCourses())
      .where((c) => c.matchesPair(pair))
      .toList();
  return DrillShareBundle(lessons: lessons, courses: courses);
}

/// Imports a bundle into [store]. Existing lessons with the same identity are
/// overwritten; existing course progress is merged (never reduced).
Future<({int lessons, int courses})> importIntoStore(
  CustomDrillStore store,
  DrillShareBundle bundle,
) async {
  for (final lesson in bundle.lessons) {
    await store.saveGenerated(lesson);
  }
  final existing = {for (final c in await store.loadCourses()) c.id: c};
  for (final course in bundle.courses) {
    final old = existing[course.id];
    final completed =
        old == null
              ? course.completedLessons
              : [
                  ...{...old.completedLessons, ...course.completedLessons},
                ]
          ..sort();
    await store.saveCourse(course.copyWith(completedLessons: completed));
  }
  return (lessons: bundle.lessons.length, courses: bundle.courses.length);
}
