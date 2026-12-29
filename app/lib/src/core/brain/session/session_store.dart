import '../../storage/app_storage.dart';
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
    this.contextText,
    this.sceneName,
    this.mode,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  final String role; // 'user' | 'assistant'

  /// What the user SEES in the bubble: their own words, or the assistant's
  /// speak text.
  final String text;

  final String? id; // matches the ChatMessage.id this turn originated from
  final ReplyMeta? meta;

  /// The assistant's raw model output, when that differs from [text].
  final String? raw;

  /// Set only when the text the MODEL saw differs from the text the USER sees —
  /// which happens for exactly one turn: the roleplay initiator. The user types
  /// "yes" (or proposes their own setting) and that is what the bubble shows,
  /// while the model receives the generated roleplay instruction.
  ///
  /// This is the user-side twin of [raw]: `text` is the display, this is the
  /// context. Without it, either the bubble would show text the user never
  /// wrote, or a reload would give the model a session that never mentions the
  /// roleplay at all.
  final String? contextText;
  final String? sceneName;

  /// The mode in effect for this turn ("free"|"roleplay"|"learn") — used to
  /// restore the session's mode on reload.
  final String? mode;
  final DateTime timestamp;

  bool get isAssistant => role == 'assistant';

  Map<String, dynamic> toJson() => {
    'role': role,
    'text': text,
    if (id != null) 'id': id,
    if (meta != null) 'meta': meta!.toJson(),
    if (raw != null) 'raw': raw,
    if (contextText != null) 'context_text': contextText,
    if (sceneName != null) 'scene_name': sceneName,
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
    contextText: json['context_text'] as String?,
    sceneName: json['scene_name'] as String?,
    mode: json['mode'] as String?,
    timestamp: json['ts'] is int
        ? DateTime.fromMillisecondsSinceEpoch(json['ts'] as int)
        : DateTime.now(),
  );
}

/// [StoredTurn.mode] value marking a turn the APP authored and deliberately put
/// into the model's history as an assistant turn — the random-topic opener.
///
/// It leads the history ON PURPOSE, which is what separates it from a dangling
/// reply: a leading assistant run left behind by a compaction cut must go (the
/// model answers an orphan badly), but this one is a conversation OPENER, and
/// dropping it on reload would leave the model with a user's answer to a
/// question it never asked.
const kAppOpenerTurn = 'topic';

/// The two halves of a user turn, ready for a [StoredTurn]: the bubble text and
/// — only when they differ — the text the model was given.
///
/// Kept as a function so the rule is stated once and testable: an ordinary turn
/// stores a single field (so existing transcripts stay byte-identical), and only
/// a turn like the roleplay initiator carries both.
({String text, String? contextText}) userTurnText({
  required String sent,
  required String display,
}) {
  final s = sent.trim();
  final d = display.trim();
  return (text: d, contextText: d == s ? null : s);
}

/// Rebuilds the API message list the model must be given when a session is
/// resumed. This is the missing half of persistence: the transcript on disk is
/// the full record the user scrolls through, and this is what actually gets
/// SENT to the LLM, so a reopened conversation keeps its memory.
///
/// Rules, each one earned by a real transcript shape:
///  * **assistant → `raw`, not `text`.** `Brain.send` records the model's raw
///    output in the history (`recordReply(rawReply)`); `text` is the cleaned
///    speak copy. Replaying `raw` makes a resumed history identical to one that
///    was never interrupted. `text` is the fallback for transcripts written
///    before `raw` was persisted.
///  * **user → `contextText` when present, else `text`.** The one user turn
///    where those differ is the roleplay initiator: the bubble shows what the
///    user actually typed ("yes", or their own scenario), the model received
///    the generated roleplay instruction. Replaying `text` there would make the
///    resumed model think the user's entire contribution was "yes" and that the
///    roleplay was never set up.
///  * **empty turns are dropped** — a blank turn teaches the model nothing and
///    wastes budget.
///  * **consecutive same-role turns are merged.** This is not hypothetical: the
///    app can be closed after the user turn is appended but before the reply
///    lands, so a transcript legitimately ends on a user turn. Merging keeps
///    that question in the context (dropping it would be exactly the memory loss
///    this fixes) while keeping roles alternating for the chat template.
///  * **leading assistant turns are dropped** so the history opens with a user
///    turn — the same rule compaction applies, for the same reason (small
///    models react badly to an orphan reply).
List<Map<String, dynamic>> contextFromTurns(List<StoredTurn> turns) {
  final out = <Map<String, dynamic>>[];
  for (final t in turns) {
    final role = t.isAssistant ? 'assistant' : 'user';
    final raw = t.raw?.trim() ?? '';
    final asContext = t.contextText?.trim() ?? '';
    final content = t.isAssistant
        ? (raw.isNotEmpty ? raw : t.text.trim())
        : (asContext.isNotEmpty ? asContext : t.text.trim());
    if (content.isEmpty) continue;
    if (out.isNotEmpty && out.last['role'] == role) {
      out[out.length - 1] = {
        'role': role,
        'content': '${out.last['content']}\n\n$content',
      };
      continue;
    }
    out.add({'role': role, 'content': content});
  }
  // Drop a leading run of assistant turns: an orphan reply confuses small
  // models. EXCEPT when the app authored it as an opener (see
  // [kAppOpenerTurn]) — that one leads the history deliberately and the model
  // has to keep believing it asked the question.
  final isAppOpener =
      turns.isNotEmpty &&
      turns.first.isAssistant &&
      turns.first.mode == kAppOpenerTurn;
  if (!isAppOpener) {
    var lead = 0;
    while (lead < out.length && out[lead]['role'] == 'assistant') {
      lead++;
    }
    if (lead > 0) out.removeRange(0, lead);
  }
  return out;
}

/// One conversation/session: full transcript persisted to
/// `sessions/<id>.json` (the user can always scroll/read everything — the AI is
/// served a subset of the same turns, rebuilt by [contextFromTurns] and
/// compacted in memory before the request is built).
class SessionStore {
  SessionStore(this.storage, this.id);

  final AppStorage storage;
  final String id;

  final List<StoredTurn> turns = [];

  /// User-chosen display name, or null to label the chat with its first
  /// message. Purely cosmetic: it is never sent to the model and never affects
  /// the id, which stays the timestamp the session was created with.
  String? name;

  /// The transcript's own `updatedAt`, preserved across [save] so a rename does
  /// not re-date the session (that would change which chat a launch reopens).
  int updatedAt = 0;

  /// The language pair this chat is tied to, as the pack id (`eng-jp`, `en-ru`,
  /// ...). Persisted with the transcript and reapplied when the chat is opened,
  /// so one chat stays Japanese while another stays German.
  ///
  /// Never used to HIDE chats from the list: a session written before this field
  /// existed has null here, and it must still be visible. Such a legacy chat
  /// keeps whatever pair global config selects until the user gives it one.
  String? languagePairId;

  /// Sets the pair and persists it, without re-dating the transcript.
  Future<void> setLanguagePair(String id) async {
    if (!_loaded) await load();
    languagePairId = id;
    await save(touchUpdatedAt: false);
  }

  bool _loaded = false;

  Future<void> load() async {
    final json = await storage.readJson(storage.sessionTranscript(id));
    if (json == null) return;
    _loaded = true;
    updatedAt = json['updatedAt'] is int ? json['updatedAt'] as int : 0;
    final n = json['name'];
    name = n is String && n.trim().isNotEmpty ? n.trim() : null;
    // Absent on every session written before Phase 21, which is all of them,
    // so this legitimately stays null rather than defaulting to a guess.
    final lp = json['language_pair'];
    languagePairId = lp is String && lp.trim().isNotEmpty ? lp.trim() : null;
    final list = json['turns'];
    if (list is List) {
      turns.clear();
      for (final t in list) {
        if (t is Map) turns.add(StoredTurn.fromJson(t.cast<String, dynamic>()));
      }
    }
  }

  /// Renames the chat. An empty/whitespace [value] clears the custom name and
  /// the chat falls back to its first-message label.
  ///
  /// Deliberately does NOT touch [updatedAt]: renaming is a cosmetic edit, and
  /// re-dating the session would silently change which chat the app reopens.
  Future<void> setName(String value) async {
    // Renaming a session that was never loaded here would otherwise save over
    // its turns with the empty in-memory list.
    if (!_loaded) await load();
    final trimmed = value.trim();
    name = trimmed.isEmpty ? null : trimmed;
    await save(touchUpdatedAt: false);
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

  /// Drops every turn from [index] onwards, IN MEMORY, without writing.
  ///
  /// Returns how many turns went. Deliberately not async: undo needs the in-memory
  /// transcript cut to be immediate, because the model's context is rebuilt from
  /// it and must not be gated behind a disk write. See [truncateFrom] for the
  /// cut-and-persist convenience.
  ///
  /// [index] is a `ChatMessage.turnIndex`, never a position in the UI list,
  /// because those two are not in lockstep -- a roleplay initiation stores a turn
  /// it never shows, so counting positions cuts the transcript in the wrong place.
  ///
  /// An index outside the range is a no-op rather than an error: undo can be
  /// pressed twice, or a turn may have been trimmed by compaction since the bubble
  /// was drawn, and neither should throw inside a tap handler.
  int cutFrom(int index) {
    if (index < 0 || index >= turns.length) return 0;
    final dropped = turns.length - index;
    turns.removeRange(index, turns.length);
    DebugLog.log(
      'SESSION-TRUNCATE',
      '«$id» dropped $dropped turn(s) from index $index, '
          'keeping ${turns.length}',
    );
    return dropped;
  }

  /// Cuts from [index] and persists. Prefer [cutFrom] plus [save] when the caller
  /// has other work to do first.
  Future<void> truncateFrom(int index) async {
    if (cutFrom(index) == 0) return;
    await save();
  }

  Future<void> save({bool touchUpdatedAt = true}) async {
    if (touchUpdatedAt) {
      updatedAt = DateTime.now().millisecondsSinceEpoch;
    }
    await storage.writeJson(storage.sessionTranscript(id), {
      'id': id,
      'updatedAt': updatedAt,
      if (name != null) 'name': name,
      // The chat's own pair. Without this, switching chats silently kept the
      // app-level pair and a Japanese transcript continued in German.
      if (languagePairId != null) 'language_pair': languagePairId,
      'turns': turns.map((t) => t.toJson()).toList(),
    });
  }

  int get charSize =>
      jsonCharSize({'turns': turns.map((t) => t.toJson()).toList()});

  /// The messages to hand the LLM when this session is resumed — the in-memory
  /// context, before compaction. Empty until [load] has run.
  List<Map<String, dynamic>> get contextMessages => contextFromTurns(turns);

  /// Token estimate of the whole transcript, used by the compaction trigger.
  int get tokenSize =>
      estimateTokens({'turns': turns.map((t) => t.toJson()).toList()});
}
