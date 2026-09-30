import 'dart:io';

import '../../storage/app_storage.dart';
import '../../debug/debug_log.dart';
import '../../stt/language_pair.dart';
import 'memory_update.dart';

/// Program-owned, user-editable profile file (`references/user.md`).
///
/// Rendered verbatim into `<user-info>` in the system prompt. The top half
/// (`# User profile`) belongs to the user; the fixed
/// `## Learning history (auto)` section is where the AI's memory writes land
/// (validated structured args → appended bullets, deduped, capped). Everything
/// stays plain Markdown so the user can edit it by hand, like skills/master.
class UserProfileFile {
  UserProfileFile(this.path);

  /// Absolute path to `references/user.md`.
  final String path;

  /// The fixed auto section header the program writes under.
  static const autoHeader = '## Learning history (auto)';

  /// Whole-file cap (chars). Auto bullets are trimmed oldest-first when over.
  static const int capChars = 3500;

  /// The `- Level:` line was REMOVED in Phase 21 Stage 4.
  ///
  /// It was a second, independent source for the player's level, clamped 0..3,
  /// while the Level setting in the voice menu clamps 1..5. A user who edited
  /// this line saw no effect and no warning. The setting is now the only level.
  /// `level()` and `setLevel` — the two readers and writer of that line — are
  /// deleted with it.
  ///
  /// The two language lines REMAIN and are still authoritative: `languagePair`
  /// reads them, and Phase 21 Stage 5 makes config.json agree with them rather
  /// than replacing them, so a hand-edited profile still works.
  static const defaultTemplate = '''# User profile

- Politeness: formal
- Target language: Japanese
- Native language: English

## Learning history (auto)
''';

  /// Cached content, kept in sync by [load]/[persist]/[reset] so the (sync)
  /// system-prompt builder can read it without touching the disk.
  String content = defaultTemplate;

  /// Reads the file (or the template on first launch). Never throws. Migrates
  /// older profiles by inserting the target/native language lines if missing.
  Future<String> load() async {
    final f = File(path);
    if (!await f.exists()) {
      content = defaultTemplate;
      return content;
    }
    try {
      final raw = await f.readAsString();
      content = raw.trim().isEmpty ? defaultTemplate : raw;
    } catch (_) {
      content = defaultTemplate;
    }
    await _ensureProfileDefaults();
    return content;
  }

  /// Keeps the two language lines present (onboarding later; defaults add
  /// Japanese/English so a fresh profile always knows what to speak).
  Future<void> _ensureProfileDefaults() async {
    final hasTarget = content.contains('Target language:');
    final hasNative = content.contains('Native language:');
    if (hasTarget && hasNative) return;
    final lines = content.split('\n');
    // Insert after the last `- ` bullet in the profile section (before `##`).
    var insertAt = lines.length;
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (l.startsWith('- ')) {
        insertAt = i + 1;
      } else if (l.startsWith('##') && i < insertAt) {
        break;
      }
    }
    final add = <String>[];
    if (!hasTarget) add.add('- Target language: Japanese');
    if (!hasNative) add.add('- Native language: English');
    lines.insertAll(insertAt, add);
    await persist(lines.join('\n'));
  }

  /// Writes [text] atomically and updates the cache.
  Future<void> persist(String text) async {
    content = text;
    final tmp = File('$path.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(path);
  }

  /// Restores the fresh first-launch template (used by Reset). The master
  /// prompt, skills and data files are untouched.
  Future<void> reset() => persist(defaultTemplate);

  /// Returns the user's language pair (target + native) parsed from the profile.
  LanguagePair get languagePair {
    final targetMatch = RegExp(r'Target language:\s*(\w+)', caseSensitive: false)
        .firstMatch(content);
    final nativeMatch = RegExp(r'Native language:\s*(\w+)', caseSensitive: false)
        .firstMatch(content);
    final target = _nameToCode(targetMatch?.group(1) ?? 'Japanese');
    final native = _nameToCode(nativeMatch?.group(1) ?? 'English');
    return LanguagePair(target: target, native_: native);
  }

  /// Updates the target and native language lines atomically.
  Future<void> setLanguagePair(LanguagePair pair) async {
    await load();
    final targetName = LanguagePair.languageNames[pair.target] ?? pair.target;
    final nativeName = LanguagePair.languageNames[pair.native_] ?? pair.native_;
    var updated = content;
    if (updated.contains('Target language:')) {
      updated = updated.replaceFirst(
        RegExp(r'- Target language:\s*\S+.*'),
        '- Target language: $targetName',
      );
    } else {
      updated = '- Target language: $targetName\n$updated';
    }
    if (updated.contains('Native language:')) {
      updated = updated.replaceFirst(
        RegExp(r'- Native language:\s*\S+.*'),
        '- Native language: $nativeName',
      );
    } else {
      updated = '- Native language: $nativeName\n$updated';
    }
    await persist(updated);
  }

  static String _nameToCode(String name) {
    final lower = name.toLowerCase();
    for (final entry in LanguagePair.languageNames.entries) {
      if (entry.value.toLowerCase() == lower) return entry.key;
    }
    return lower.substring(0, 2);
  }

  /// Applies a structured [MemoryUpdate] by appending bullets under the auto
  /// section: profile scalars (level/politeness/nativeLanguage) replace older
  /// lines of the same key; everything else dedupes by exact line. Returns
  /// whether the file is still over [capChars] after trimming.
  Future<bool> applyUpdate(MemoryUpdate update) async {
    if (update.isEmpty) return false;
    await load();

    var parts = _splitAuto(content.split('\n'));
    final newLines = <String>[];

    for (final e in update.user.entries) {
      final label = e.key;
      if (label == 'level' ||
          label == 'politeness' ||
          label == 'nativeLanguage') {
        parts.auto.removeWhere((l) => l.trimLeft().startsWith('- $label:'));
      }
      final value = e.value is List
          ? (e.value as List).join(', ')
          : '${e.value}';
      newLines.add('- $label: $value');
    }
    for (final key in ['topics', 'learned', 'mistakes', 'notes']) {
      final items = _items(update, key);
      for (final item in items) {
        if (item.trim().isEmpty) continue;
        newLines.add('- $key: ${item.trim()}');
      }
    }
    if (newLines.isEmpty) return false;

    for (final line in newLines) {
      if (!parts.auto.contains(line)) parts.auto.add(line);
    }
    await persist(_rebuild(parts));
    DebugLog.log(
      'MEM-APPLY',
      'added=${newLines.length} totalAuto=${parts.auto.length} '
      'chars=${content.length}',
    );
    return enforceCap();
  }

  /// Trims oldest auto bullets until the file fits [capChars]; returns true if
  /// it is STILL over (the user-owned part is too big on its own).
  Future<bool> enforceCap() async {
    await load();
    var parts = _splitAuto(content.split('\n'));
    var rebuilt = _rebuild(parts);
    while (rebuilt.length > capChars && parts.auto.isNotEmpty) {
      parts.auto.removeAt(0);
      rebuilt = _rebuild(parts);
    }
    if (rebuilt != content) await persist(rebuilt);
    return rebuilt.length > capChars;
  }

  /// One-time migration: folds any legacy `memory/user.json` + `brain.json`
  /// into `user.md`, then deletes the `memory/` directory.
  Future<void> migrateLegacy(AppStorage storage) async {
    final u = await storage.readJson(storage.userMemoryFile());
    final b = await storage.readJson(storage.brainMemoryFile());
    if (u == null && b == null) return;

    await load();
    final parts = _splitAuto(content.split('\n'));
    void add(String line) {
      if (!parts.auto.contains(line)) parts.auto.add(line);
    }

    void addMap(Map<String, dynamic> map) {
      map.forEach((k, v) {
        if (v is List) {
          for (final x in v) {
            if (x is String && x.trim().isNotEmpty) add('- $k: ${x.trim()}');
          }
        } else if (v != null && '$v'.trim().isNotEmpty) {
          add('- $k: $v');
        }
      });
    }

    addMap(u ?? const {});
    addMap(b ?? const {});
    await persist(_rebuild(parts));

    await _deleteIfExists(storage.userMemoryFile());
    await _deleteIfExists(storage.brainMemoryFile());
    final dir = File(storage.userMemoryFile().path).parent;
    if (await dir.exists()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
    DebugLog.log('MEM-APPLY', 'migrated legacy memory into user.md');
  }

  static Future<void> _deleteIfExists(File f) async {
    if (await f.exists()) {
      try {
        await f.delete();
      } catch (_) {}
    }
  }

  /// (before incl. header, auto bullets, after) split at `## Learning history`.
  static ({List<String> before, List<String> auto, List<String> after})
      _splitAuto(List<String> lines) {
    final hdr = lines.indexWhere((l) => l.trim() == autoHeader);
    if (hdr < 0) {
      return (
        before: lines,
        auto: <String>[],
        after: <String>[],
      );
    }
    final before = lines.sublist(0, hdr + 1);
    final rest = lines.sublist(hdr + 1);
    var end = 0;
    while (end < rest.length && !rest[end].trimLeft().startsWith('## ')) {
      end++;
    }
    return (
      before: before,
      auto: rest.sublist(0, end),
      after: rest.sublist(end),
    );
  }

  static String _rebuild(
    ({List<String> before, List<String> auto, List<String> after}) parts,
  ) {
    return [
      ...parts.before,
      ...parts.auto,
      ...parts.after,
    ].join('\n');
  }

  static List<String> _items(MemoryUpdate u, String key) {
    switch (key) {
      case 'topics':
        return u.topics;
      case 'learned':
        return u.learned;
      case 'mistakes':
        return u.mistakes;
      case 'notes':
        return u.notes;
    }
    return const [];
  }
}