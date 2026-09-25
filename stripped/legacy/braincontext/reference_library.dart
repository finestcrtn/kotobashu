import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:yaml/yaml.dart';

import '../../debug/debug_log.dart';

/// One discovered reference/skill file under `references/`: a display name, its
/// relative path (what the model passes to `read_reference`), an optional
/// trigger sentence (the "use this when …" line shown to the model), and an
/// optional list of trigger keywords that make the app preload the file.
class ReferenceFile {
  const ReferenceFile({
    required this.name,
    required this.file,
    required this.description,
    this.triggers = const [],
    this.persistent = false,
    this.roleplay = false,
    this.enabled = true,
    this.body = '',
  });

  final String name;
  final String file;
  final String description;

  /// Keywords (e.g. `["zebra"]`) that, when the user says them, make the app
  /// fold this file into the request automatically — the reliable fast path
  /// for small local models that won't self-trigger a tool call.
  final List<String> triggers;

  /// Persistent skill (`mode: persistent`): an ALWAYS-ACTIVE rule — personality,
  /// formatting, examples, a trailing phrase, anything. Its [body] is injected
  /// straight into the master prompt (right after it) and it is never listed
  /// for reads or triggers.
  final bool persistent;

  /// Roleplay scenario (`roleplay: true`): a beat-scripted scene picked by the
  /// app when the user greets/opens no topic; the body's BEATS keep it going.
  final bool roleplay;

  /// `enabled: false` in the front-matter/meta keeps the file on disk but makes
  /// the app ignore it entirely (not listed, not preloaded, not injected).
  /// Defaults to `true` — a skill without this field loads normally.
  final bool enabled;

  /// The instruction body (everything after the front-matter).
  final String body;
}

/// Discovers reference/skill files at launch (opencode/Claude-Code skills
/// style) and builds the `<available-references>` prompt block.
///
/// Content is NEVER in code: whatever the user drops under `references/` is
/// picked up. Two conventions are supported for the index metadata:
/// - Markdown/text: optional YAML front-matter (`---` … `---`) with `name` and
///   `description` (the trigger sentence the model uses to decide to read it).
/// - JSON data files: optional top-level `meta: {name, description}` (so real
///   grammar DBs stay valid JSON).
/// Files without metadata are still listed (by filename stem) so the model
/// knows they exist.
class ReferenceLibrary {
  ReferenceLibrary();

final List<ReferenceFile> _files = [];
  final List<ReferenceFile> _persistent = [];
  final List<ReferenceFile> _roleplay = [];
  String _directory = '';

  List<ReferenceFile> get files => List.unmodifiable(_files);

  /// Persistent skills (`mode: persistent`).
  List<ReferenceFile> get persistentFiles => List.unmodifiable(_persistent);

  /// Roleplay scenarios (`roleplay: true`) — beat-scripted scenes the app can
  /// offer when the user has no topic.
  List<ReferenceFile> get roleplayFiles => List.unmodifiable(_roleplay);

  /// How many files the prompt block may list (keeps the small local window
  /// safe if a huge library is dropped in).
  static const int maxIndexFiles = 50;

  /// How many triggered files to preload into one request.
  static const int maxPreloadFiles = 2;

  /// Total chars cap for a preload block.
  static const int maxPreloadChars = 2000;

  /// Walks [directory] recursively ONCE (call at launch). Never throws: a
  /// missing or unreadable directory just yields an empty library.
  Future<void> discover(String directory) async {
    _files.clear();
    _persistent.clear();
    _roleplay.clear();
    _directory = directory;
    final root = Directory(directory);
    if (!await root.exists()) {
      DebugLog.log('REF-INDEX', '«$directory» missing');
      return;
    }

    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final rel = _relative(root.path, entity.path);
      if (rel.isEmpty) continue;
      final stemName = File(rel).uri.pathSegments.last;
      // master.md + user.md are prompt blocks (already in the system prompt) —
      // reading them back would be pointless. modes/* are prompt blocks too and
      // mistakes.md is app-owned study data. Also skip hidden and temp files.
      if (stemName == 'master.md' ||
          stemName == 'user.md' ||
          stemName == 'mistakes.md') {
        continue;
      }
      if (rel.startsWith('modes/')) {
        continue;
      }
      if (stemName.startsWith('.') || stemName.endsWith('.tmp')) continue;
final info = await _parse(entity, rel);
      if (info == null) continue;
      if (!info.enabled) {
        DebugLog.log('REF-INDEX', '«$rel» name=${info.name} disabled — skipped');
        continue;
      }
      if (info.roleplay) {
        _roleplay.add(info);
      } else {
        (info.persistent ? _persistent : _files).add(info);
      }
    }
    _files.sort((a, b) => a.file.compareTo(b.file));
    _persistent.sort((a, b) => a.name.compareTo(b.name));
    _roleplay.sort((a, b) => a.name.compareTo(b.name));

    DebugLog.log(
      'REF-INDEX',
      'discovered ${_files.length} reference files + ${_persistent.length} '
      'persistent skills + ${_roleplay.length} roleplays',
    );
    for (final f in _files) {
      final desc = f.description.isEmpty
          ? '(no trigger)'
          : (f.description.length > 80
              ? '${f.description.substring(0, 80)}…'
              : f.description);
      DebugLog.log('REF-INDEX', '«${f.file}» name=${f.name} desc=$desc');
    }
    for (final f in _persistent) {
      DebugLog.log('REF-INDEX', '«${f.file}» PERSISTENT name=${f.name}');
    }
  }

  /// The `<persistent>` blocks for persistent skills (`mode: persistent`):
  /// their instruction bodies, wrapped in stable name-sorted tags — injected
  /// right after the master prompt. Empty string when there are none.
  String persistentBlocks() {
    final blocks = <String>[];
    for (final f in _persistent) {
      final body = f.body.trim();
      if (body.isEmpty) continue;
      blocks.add('<persistent:${f.name}>\n$body\n</persistent:${f.name}>');
    }
    return blocks.isEmpty ? '' : blocks.join('\n\n');
  }

  /// The `<available-references>` block for the system prompt: name + relative
  /// path, plus the trigger sentence when present. Empty string when nothing
  /// was discovered (or discovery never ran).
  String availableBlock() {
    if (_files.isEmpty) return '';
    final lines = <String>['<available-references>'];
    for (final f in _files.take(maxIndexFiles)) {
      lines.add(f.description.trim().isEmpty
          ? '- ${f.name} (${f.file})'
          : '- ${f.name} (${f.file}): ${f.description.trim()}');
    }
    lines.add('</available-references>');
    return lines.join('\n');
  }

  Future<ReferenceFile?> _parse(File file, String rel) async {
    late String raw;
    try {
      raw = await file.readAsString();
    } catch (_) {
      return null;
    }
    var name = _stem(rel);
    var description = '';
    var triggers = const <String>[];
    var persistent = false;
    var roleplay = false;
    var enabled = true;
    var body = raw;

    if (rel.toLowerCase().endsWith('.json')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['meta'] is Map) {
          final meta = decoded['meta'] as Map;
          if (meta['name'] is String &&
              (meta['name'] as String).trim().isNotEmpty) {
            name = (meta['name'] as String).trim();
          }
          if (meta['description'] is String) {
            description = (meta['description'] as String).trim();
          }
          triggers = _list(meta['triggers']);
          persistent = meta['mode'] == 'persistent';
          roleplay = meta['roleplay'] == true;
          enabled = meta['enabled'] is bool ? meta['enabled'] as bool : true;
        }
      } catch (_) {}
    } else {
      final fm = _frontMatter(raw);
      if (fm != null) {
        if (fm['name'] is String && (fm['name'] as String).trim().isNotEmpty) {
          name = (fm['name'] as String).trim();
        }
        if (fm['description'] is String) {
          description = (fm['description'] as String).trim();
        }
        triggers = _list(fm['triggers']);
        persistent = fm['mode'] == 'persistent';
        roleplay = fm['roleplay'] == true;
        enabled = fm['enabled'] is bool ? fm['enabled'] as bool : true;
        body = _bodyAfterFrontMatter(raw);
      }
    }

    return ReferenceFile(
      name: name,
      file: rel,
      description: description,
      triggers: triggers,
      persistent: persistent,
      roleplay: roleplay,
      enabled: enabled,
      body: body,
    );
  }

  /// Everything in [raw] after the closing `---` of the front-matter (the
  /// instruction body); the whole text when there is no front-matter.
  static String _bodyAfterFrontMatter(String raw) {
    final trimmed = raw.trimLeft();
    if (!trimmed.startsWith('---')) return raw;
    final close = trimmed.indexOf('\n---');
    if (close < '---'.length) return raw;
    var body = trimmed.substring(close + '---'.length);
    // Drop stray leading blank lines / a leftover list marker from the block.
    body = body.replaceFirst(RegExp(r'^\s*(?:-\s*)?\n+'), '');
    return body.trimRight();
  }

  static List<String> _list(Object? value) {
    if (value is! List) return const [];
    return value.whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  }

  /// Scans [text] for any file's trigger keywords and, for every match, reads
  /// the file (bounded) and returns a `<triggered-reference>` block to fold
  /// into the request — the reliable fast path for models that won't decide to
  /// call `read_reference` themselves. Returns '' when nothing matched.
  Future<String> preloadFor(String text) async {
    if (text.trim().isEmpty) return '';
    final lower = text.toLowerCase();
    final matched = <String>{};
    for (final f in _files) {
      if (f.triggers.isEmpty) continue;
      final hit = f.triggers.any(
        (kw) => kw.trim().isNotEmpty ? _keywordHit(lower, kw.trim()) : false,
      );
      if (hit) matched.add(f.file);
    }
    if (matched.isEmpty) return '';

    final parts = <String>[];
    var total = 0;
    for (final file in matched.take(maxPreloadFiles)) {
      final content = await _read(file);
      if (content == null) continue;
      if (total + content.length > maxPreloadChars) break;
      total += content.length;
      parts.add(
        '<triggered-reference file="$file">\n$content\n</triggered-reference>',
      );
    }
    if (parts.isEmpty) return '';
    DebugLog.log('REF-PRELOAD', matched.take(maxPreloadFiles).join(' | '));
    return parts.join('\n\n');
  }

  /// Latin/alphanumeric keywords match on word boundaries ("67" won't fire
  /// inside "467"); CJK / other-script keywords match as exact substrings.
  static bool _keywordHit(String lowerText, String kw) {
    final isAscii = RegExp(r'^[\x00-\x7F]+$').hasMatch(kw);
    if (!isAscii) return lowerText.contains(kw);
    return RegExp('\\b${RegExp.escape(kw.toLowerCase())}\\b')
        .hasMatch(lowerText);
  }

  Future<String?> _read(String file) async {
    final f = File('$_directory/$file');
    if (!await f.exists()) {
      DebugLog.log('REF-PRELOAD', 'missing «$file»');
      return null;
    }
    final raw = await f.readAsString();
    return raw.length > maxPreloadChars
        ? raw.substring(0, maxPreloadChars)
        : raw;
  }

  /// Picks a random ready-to-run roleplay scenario, optionally avoiding
  /// [excludeName] (the currently-active one) so we don't repeat it.
  ReferenceFile? randomRoleplay({String? excludeName}) {
    if (_roleplay.isEmpty) return null;
    var pool = _roleplay;
    if (excludeName != null && _roleplay.length > 1) {
      pool = _roleplay.where((f) => f.name != excludeName).toList();
    }
    if (pool.isEmpty) pool = _roleplay;
    return pool[_random.nextInt(pool.length)];
  }

  static final _random = Random();

  /// A `<roleplay>` block with the scenario body, for folding into the request
  /// when the app takes the initiative.
  Future<String> roleplayBlock(ReferenceFile scene) async {
    var body = scene.body.trim();
    if (body.isEmpty) {
      body = (await _read(scene.file)) ?? '';
    }
    return '<roleplay name="${scene.name}">\n$body\n</roleplay>';
  }

  /// Parses the YAML between a leading `---` line and the next `---` line.
  static Map<String, dynamic>? _frontMatter(String raw) {
    final trimmed = raw.trimLeft();
    if (!trimmed.startsWith('---')) return null;
    final close = trimmed.indexOf('\n---');
    if (close < '---'.length) return null;
    final yamlText = trimmed.substring('---'.length, close);
    try {
      final y = loadYaml(yamlText);
      if (y is Map) {
        return y.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}
    return null;
  }

  static String _relative(String root, String path) {
    if (!path.startsWith(root)) return '';
    final rel = path.substring(root.length);
    return rel.startsWith('/') ? rel.substring(1) : rel;
  }

  static String _stem(String rel) {
    final base = File(rel).uri.pathSegments.last;
    final dot = base.lastIndexOf('.');
    return dot > 0 ? base.substring(0, dot) : base;
  }
}