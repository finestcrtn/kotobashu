// Local cache for generated CustomDrill resources. One JSON file per
// pair + level + topic, written atomically. Premade resources stay bundled as
// assets and are not copied here.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/stt/language_pair.dart';
import 'custom_drill_resource.dart';

class CustomDrillStore {
  CustomDrillStore(String storageRoot)
    : _dir = Directory(p.join(storageRoot, 'custom_drill', 'resources'));

  final Directory _dir;

  void _ensureDir() {
    if (!_dir.existsSync()) _dir.createSync(recursive: true);
  }

  String filePathFor(DrillResource resource) {
    final topic = resource.topic.trim().toLowerCase();
    final slug = topic
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final shortSlug = slug.length > 32 ? slug.substring(0, 32) : slug;
    final hash = sha256.convert(utf8.encode(topic)).toString().substring(0, 8);
    final name =
        '${resource.targetLang}-${resource.nativeLang}_'
        '${resource.level.id}_${shortSlug.isEmpty ? 'topic' : shortSlug}_$hash.json';
    return p.join(_dir.path, name);
  }

  /// Synchronous filesystem I/O kept inside async API so Flutter widget tests
  /// (fake async) and the app both complete without runAsync.
  Future<void> saveGenerated(DrillResource resource) async {
    _ensureDir();
    final dest = File(filePathFor(resource));
    final tmp = File('${dest.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(resource.toJson()), flush: true);
    if (dest.existsSync()) dest.deleteSync();
    tmp.renameSync(dest.path);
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
        entries.add((resource: parsed, modified: entity.lastModifiedSync()));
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
}
