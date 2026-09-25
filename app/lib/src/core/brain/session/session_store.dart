import '../../storage/app_storage.dart';
import '../compaction/scene_reviewer.dart';
import '../output/reply_parser.dart';
import '../token_estimate.dart';
import '../../debug/debug_log.dart';

/// One stored turn in a session transcript.
class StoredTurn {
  StoredTurn({
    required this.role,
    required this.text,
    this.id,
    this.meta,
    this.raw,
    this.sceneName,
    this.sceneReport,
    this.mode,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  final String role; // 'user' | 'assistant'
  final String text; // user's words, or the assistant's speak text
  final String? id; // matches the ChatMessage.id this turn originated from
  final ReplyMeta? meta;
  final String? raw;
  final String? sceneName;
  final SceneReport? sceneReport;

  /// The mode in effect for this turn ("free"|"roleplay"|"learn") — used to
  /// restore the session's mode on reload.
  final String? mode;
  final DateTime timestamp;

  bool get isAssistant => role == 'assistant';
  bool get hasSceneReport => sceneReport != null;

  Map<String, dynamic> toJson() => {
        'role': role,
        'text': text,
        if (id != null) 'id': id,
        if (meta != null) 'meta': meta!.toJson(),
        if (raw != null) 'raw': raw,
        if (sceneName != null) 'scene_name': sceneName,
        if (sceneReport != null) 'scene_report': sceneReport!.toJson(),
        if (mode != null) 'mode': mode,
        'ts': timestamp.millisecondsSinceEpoch,
      };

  factory StoredTurn.fromJson(Map<String, dynamic> json) => StoredTurn(
        role: json['role'] as String? ?? 'user',
        text: json['text'] as String? ?? '',
        id: json['id'] as String?,
        meta: json['meta'] is Map
            ? ReplyMeta.fromJson(json['meta'] as Map<String, dynamic>)
            : null,
        raw: json['raw'] as String?,
        sceneName: json['scene_name'] as String?,
        sceneReport: json['scene_report'] is Map
            ? SceneReport.fromJson(
                json['scene_report'] as Map<String, dynamic>)
            : null,
        mode: json['mode'] as String?,
        timestamp: json['ts'] is int
            ? DateTime.fromMillisecondsSinceEpoch(json['ts'] as int)
            : DateTime.now(),
      );
}

/// One conversation/session: full transcript persisted to
/// `sessions/<id>.json` (the user can always scroll/read everything — the AI
/// is served the compacted version separately, built by the compactor).
class SessionStore {
  SessionStore(this.storage, this.id);

  final AppStorage storage;
  final String id;

  final List<StoredTurn> turns = [];

  Future<void> load() async {
    final json = await storage.readJson(storage.sessionTranscript(id));
    if (json == null) return;
    final list = json['turns'];
    if (list is List) {
      turns.clear();
      for (final t in list) {
        if (t is Map) turns.add(StoredTurn.fromJson(t.cast<String, dynamic>()));
      }
    }
  }

  Future<void> append(StoredTurn turn) async {
    turns.add(turn);
    DebugLog.log(
      'SESSION-APPEND',
      '«$id» ${turn.role} turns=${turns.length} '
      'tokens=${estimateTokens({'turns': turns.map((t) => t.toJson()).toList()})}',
    );
    await save();
  }

  Future<void> save() async {
    await storage.writeJson(storage.sessionTranscript(id), {
      'id': id,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
      'turns': turns.map((t) => t.toJson()).toList(),
    });
  }

  int get charSize => jsonCharSize(
        {'turns': turns.map((t) => t.toJson()).toList()},
      );

  /// Token estimate of the whole transcript, used by the compaction trigger.
  int get tokenSize => estimateTokens(
        {'turns': turns.map((t) => t.toJson()).toList()},
      );
}