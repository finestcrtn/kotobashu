import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../debug/debug_log.dart';
import 'app_paths.dart';

/// Fixed on-disk layout under [AppPaths.dataRoot]:
///
///   config.json               non-memory settings (survives user flush)
///   prompt_overrides.json     user prompt/injection overrides and custom injections
///   references/user.md        editable user profile/learning (wiped on reset)
///   references/…              user data, dictionaries, mistakes log (reset-safe)
///   sessions/`<id>`.json      full transcript (user can scroll/read)
///   sessions/`<id>`.context.json  reserved; the LLM context is REBUILT from
///                             the transcript in memory (contextFromTurns) and
///                             compacted per request, never persisted
///   sessions/`<id>`/          audio files for the session
class AppStorage {
  AppStorage(this.root);

  /// Root directory (injected for tests; the app resolves it from `path_provider`).
  final String root;

  /// The app's data root, from `path_provider`.
  ///
  /// **This used to build the path by hand** from `XDG_DATA_HOME`/`HOME`, which
  /// is correct on exactly one operating system. On Windows it produced
  /// `C:/.local/share/com.kotoba.kotoba`. Every other place in the app already
  /// asked `path_provider` correctly, so this was the last hand-rolled answer
  /// and the reason two thirds of the app agreed on a data directory and one
  /// third did not.
  static Future<String> systemDefaultRoot() async {
    var root = (await getApplicationSupportDirectory()).path;
    // Older macOS builds ran inside App Sandbox, so path_provider put all data
    // (including multi-GB downloaded models) in the sandbox container. The
    // unsandboxed build must keep using that directory when it exists, or users
    // would be asked to download every model again. Every consumer of the data
    // root goes through here so config, sessions and models never split.
    if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        final legacy =
            '$home/Library/Containers/com.kotoba.kotoba/Data/Library/'
            'Application Support/com.kotoba.kotoba';
        if (root != legacy && Directory(legacy).existsSync()) {
          root = legacy;
          DebugLog.log('PATHS', 'using existing macOS container data: $legacy');
        }
      }
    }
    return root;
  }

  late final Directory _base = Directory(root);

  String get path => _base.path;

  bool _ready = false;

  /// Creates the directory tree on first use.
  Future<void> init() async {
    if (_ready) return;
    await Directory('$root/sessions').create(recursive: true);
    _ready = true;
  }

  File configFile() => File('$root/config.json');

  /// Legacy JSON memory files (removed in favor of `references/user.md`);
  /// kept only for one-time migration + tests.
  File userMemoryFile() => File('$root/memory/user.json');

  File brainMemoryFile() => File('$root/memory/brain.json');

  File sessionTranscript(String id) => File('$root/sessions/$id.json');

  File sessionContextFile(String id) => File('$root/sessions/$id.context.json');

  Directory sessionAudioDir(String id) => Directory('$root/sessions/$id');

  List<String> sessionIds() {
    final dir = Directory('$root/sessions');
    if (!dir.existsSync()) return const [];
    final ids = <String>{};
    for (final f in dir.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (name.endsWith('.context.json')) {
        ids.add(name.substring(0, name.length - '.context.json'.length));
      } else if (name.endsWith('.json')) {
        ids.add(name.substring(0, name.length - '.json'.length));
      }
    }
    ids.removeWhere((id) => id.isEmpty || id == '_scratch');
    return ids.toList()..sort();
  }

  /// The display labels for every saved chat, keyed by session id.
  ///
  /// A user-chosen name always wins. Otherwise the chat is labelled with its
  /// first message — whether the user or the assistant sent it — with runs of
  /// whitespace collapsed so a multi-line opener still fits one row. Chats with
  /// no messages have no entry; the UI supplies its own empty-chat fallback.
  /// One read per session, synchronous so opening the Chats list paints the
  /// real labels on the first frame instead of flashing a generic fallback.
  Map<String, String> loadSessionNames() {
    final names = <String, String>{};
    for (final id in sessionIds()) {
      final json = _readJsonSync(sessionTranscript(id));
      if (json == null) continue;
      final n = json['name'];
      if (n is String && n.trim().isNotEmpty) {
        names[id] = n.trim();
        continue;
      }
      final title = _firstMessageTitle(json['turns']);
      if (title != null) names[id] = title;
    }
    return names;
  }

  Map<String, dynamic>? _readJsonSync(File file) {
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// The first non-empty message text in a raw transcript's `turns` list,
  /// collapsed to a single line. Null when the chat has no messages yet.
  String? _firstMessageTitle(Object? turns) {
    if (turns is! List) return null;
    for (final turn in turns) {
      if (turn is! Map) continue;
      final text = turn['text'];
      if (text is! String) continue;
      final collapsed = text.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (collapsed.isEmpty) continue;
      return collapsed;
    }
    return null;
  }

  /// Silently deletes every saved chat whose transcript has zero turns, except
  /// [keepId] (the chat being opened or just created). Called whenever another
  /// chat is opened so abandoned empty chats never accumulate in the list.
  /// Best-effort: an unreadable or undeletable file is skipped, never surfaced.
  void deleteEmptySessions({String? keepId}) {
    for (final id in sessionIds()) {
      if (id == keepId) continue;
      try {
        final json = _readJsonSync(sessionTranscript(id));
        if (json == null) continue;
        final turns = json['turns'];
        if (turns is! List || turns.isNotEmpty) continue;
        final f = sessionTranscript(id);
        if (f.existsSync()) f.deleteSync();
        final cf = sessionContextFile(id);
        if (cf.existsSync()) cf.deleteSync();
        final audio = sessionAudioDir(id);
        if (audio.existsSync()) audio.deleteSync(recursive: true);
        DebugLog.log('SESSION-DELETE', '«$id» (empty)');
      } catch (_) {
        // Cleanup is cosmetic; never break opening a chat over it.
      }
    }
  }

  /// The session to open on launch: the one written most recently. Returns null
  /// on a first run (no transcripts at all), which the app treats as "start a
  /// new session".
  ///
  /// Ranked by the transcript's own `updatedAt`, falling back to the file's mtime
  /// for transcripts written before that field existed. This is what makes the
  /// app reopen where the user left off instead of hard-coding an id that may
  /// hold a different conversation — or nothing at all.
  Future<String?> latestSessionId() async {
    final dir = Directory('$root/sessions');
    if (!dir.existsSync()) return null;
    String? bestId;
    var bestAt = -1;
    for (final f in dir.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (!name.endsWith('.json') || name.endsWith('.context.json')) {
        continue;
      }
      final id = name.substring(0, name.length - '.json'.length);
      if (id.isEmpty || id == '_scratch') continue;
      var at = f.statSync().modified.millisecondsSinceEpoch;
      final json = await readJson(f);
      if (json != null && json['updatedAt'] is int) {
        at = json['updatedAt'] as int;
      }
      if (at > bestAt) {
        bestAt = at;
        bestId = id;
      }
    }
    return bestId;
  }

  Future<Map<String, dynamic>?> readJson(File file) async {
    if (!await file.exists()) {
      if (DebugLog.verbose) {
        DebugLog.log('STORE-READ', '«${file.path}» missing');
      }
      return null;
    }
    try {
      final raw = await file.readAsString();
      if (DebugLog.verbose) {
        DebugLog.log('STORE-READ', '«${file.path}» bytes=${raw.length}');
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Atomic write: serialize to a temp file, then rename over the target so a
  /// crash mid-write can never corrupt a memory/transcript file.
  Future<void> writeJson(File file, Map<String, dynamic> json) async {
    final encoded = jsonEncode(json);
    DebugLog.log(
      'STORE-WRITE',
      '«${file.path}» bytes=${encoded.length}',
    );
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(encoded, flush: true);
    await tmp.rename(file.path);
  }

  Future<void> writeString(File file, String content) async {
    DebugLog.log(
      'STORE-WRITE',
      '«${file.path}» bytes=${content.length}',
    );
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(file.path);
  }

  /// Deletes the user's sessions (flush) and any legacy `memory/` dir. Durable
  /// content — config.json, references/ (master prompt, user.md is reset by the
  /// caller, skills, data), models — is untouched.
  Future<void> flushUser() async {
    _ready = false;
    await Directory('$root/sessions').delete(recursive: true);
    final legacyMemory = Directory('$root/memory');
    if (await legacyMemory.exists()) {
      await legacyMemory.delete(recursive: true);
    }
    await init();
  }
}

/// Number of characters a JSON-serialized value contributes — used for size
/// accounting before writing memory files.
int jsonCharSize(Object value) => jsonEncode(value).length;