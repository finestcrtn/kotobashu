import 'dart:convert';

import '../memory/user_profile_file.dart';
import '../session/session_store.dart';
import '../llm_client.dart';
import '../token_estimate.dart';
import '../../debug/debug_log.dart';

/// Compaction budgets, token-based like opencode but scaled ~4x smaller: this
/// is lightweight teaching context and the local model has a modest (but cheap)
/// window.
class CompactionLimits {
  /// Recent session turns kept verbatim in front of the model (opencode 8k →
  /// 2k).
  static const int sessionKeepTokens = 2000;

  /// Extra tokens of headroom before a session compaction is triggered. Kept
  /// tight so the served context actually uses the window, and the trigger
  /// (served-context based) fires every handful of turns rather than every
  /// turn.
  static const int sessionBufferTokens = 2048;

  /// Hard cap on a generated summary (opencode 4k → 1k).
  static const int summaryCapTokens = 1000;

  /// Context windows for the two swappable providers.
  static const int onlineContextTokens = 200000; // big-pickle
  static const int localContextTokens = 16384; // llama-server (default; see
  // config knob `ctx_tokens` — chat_page overrides via _activeContextTokens)

  /// Default max output tokens our requests ask for.
  static const int maxOutputTokens = 1024;

  /// Window left for the assembled request before compaction fires: the model
  /// context minus the larger of the output budget or the compaction buffer.
  static int usableTokens({
    int contextTokens = localContextTokens,
    int maxOutput = maxOutputTokens,
  }) {
    final reserve = maxOutput > sessionBufferTokens
        ? maxOutput
        : sessionBufferTokens;
    return contextTokens > 0 ? contextTokens - reserve : 0;
  }
}

/// Token estimate of what the NEXT request would actually carry: the system
/// prompt, the session's live messages, and an optional pending user message.
/// Used by the compaction trigger so it fires on the SERVED context — not the
/// ever-growing full transcript.
int estimateServedTokens({
  required String systemPrompt,
  required List<Map<String, dynamic>> messages,
  String? pendingText,
}) {
  return estimateTokens([
    systemPrompt,
    messages,
    if (pendingText != null && pendingText.trim().isNotEmpty)
      {'role': 'user', 'content': pendingText},
  ]);
}

/// Persisted compacted context for one session (`<id>.context.json`): the
/// ordered list of prior summaries plus the recent turns kept verbatim. The
/// full transcript (`<id>.json`) is never touched — the user can always browse
/// it; only what the AI sees changes.
class SessionContext {
  SessionContext({this.summaries = const [], this.recentTurns = const []});

  final List<String> summaries;
  final List<Map<String, dynamic>> recentTurns;

  Map<String, dynamic> toJson() => {
        'summaries': summaries,
        'recentTurns': recentTurns,
      };

  /// The API messages to restore into the session, opencode v2-style: one
  /// `<conversation-checkpoint>` user message carrying the prior summaries and
  /// the recent tail verbatim, so the model has background but no fake turns.
  List<Map<String, dynamic>> asMessages() {
    if (summaries.isEmpty && recentTurns.isEmpty) return const [];
    final summaryText = summaries.join('\n\n');
    final recentText = recentTurns
        .map((t) =>
            '[${(t['role'] == 'assistant' ? 'Assistant' : 'User')}]: '
            '${t['text']?.toString() ?? ''}')
        .join('\n\n');
    final checkpoint = '''<conversation-checkpoint>
This is a summary and record of the earlier part of this lesson. Treat it as background context, not as a new message to reply to.
<summary>
${summaryText.isEmpty ? '(none)' : summaryText}
</summary>

<recent-context>
${recentText.isEmpty ? '(none)' : recentText}
</recent-context>
</conversation-checkpoint>''';
    return [
      {'role': 'user', 'content': checkpoint},
    ];
  }

  List<Map<String, dynamic>> recentTurnsAsMessages() => [
        for (final t in recentTurns)
          {
            'role': t['role'] == 'assistant' ? 'assistant' : 'user',
            'content': t['text']?.toString() ?? '',
          },
      ];
}

/// Teaching-flavored summary template (kept structured so another tutor can
/// continue the work).
const sessionCompactTemplate = '''
Output exactly the Markdown structure shown inside <template> and keep the section order unchanged. Do not include the <template> tags in your response.
<template>
## Objective
- [one or two brief sentences describing what the learner is working on]

## Important Details
- [exact context needed to continue: level, situation, roleplay scene, corrections given; otherwise "(none)"]

## Work State
### Completed
- [what the learner now knows / what the scene covered; otherwise "(none)"]

### Active
- [current exercise, scene, or topic being practiced; otherwise "(none)"]

### Blocked
- [what the learner struggled with or has not practiced yet; otherwise "(none)"]

## Next Move
1. [the immediate next line for the learner to say, or next exercise]
2. [next suggestion if known]

## Vocab & Grammar Covered
- [vocabulary / grammar points used or taught; otherwise "(none)"]
</template>

Rules:
- Keep every section, even when empty.
- Use terse bullets, not prose.
- Preserve exact Japanese sentences, corrections and phrases when known.
- Do not mention the summary process or that context was compacted.
''';

const _sessionUpdateInstructions = '''
The <prior-summary> summarizes everything before the <conversation> above. Build a NEW summary that combines both. The <prior-summary> is discarded after this: anything you do not carry into the new summary is lost.

Carry forward objectives, constraints, the level, politeness setting, ongoing scenes and decisions from the <prior-summary> even when the <conversation> does not mention them. Drop only what is finished and no longer needed. The <conversation> is more recent; where it conflicts, the conversation wins. Add new progress and move completed work to Completed.
''';

/// Profile-compaction prompt: rewrites the editable Markdown profile shorter.
const profileCompactTemplate = '''
Rewrite the user-profile Markdown below into a SHORTER version that keeps every section and the most important durable information, and nothing else:
- Keep "# User profile" and Level / Politeness / Native language / Goals / Interests if present.
- Merge the bullets under "## Learning history (auto)" down to the most valuable ~10; keep that header even if its list becomes empty.
- Return ONLY the Markdown. No fences, no explanations.
''';

/// Program-side compaction advisor. The AI never touches files: it receives a
/// serialized slice plus a template and returns the shortened text, which the
/// program validates and persists atomically.
class Compactor {
  Compactor({LlmClient? client}) : _client = client ?? LlmClient();

  final LlmClient _client;

  /// Compacts a session: head summarized, recent tail kept verbatim, result
  /// stored in `<id>.context.json`. Returns the summary (or null on failure).
  Future<String?> compactSession(
    SessionStore session,
  ) async {
    final ctx = await _readContext(session);
    final priorSummary =
        (ctx == null || ctx.summaries.isEmpty) ? null : ctx.summaries.last;

    final result = _select(session.turns, CompactionLimits.sessionKeepTokens);
    if (result.head.isEmpty && priorSummary == null) return null;

    DebugLog.log(
      'COMPACT-START',
      '«${session.id}» head=${result.head.length} turns '
      'recent=${result.recent.length} turns '
      'summaries=${ctx?.summaries.length ?? 0}',
    );

    final conversation = result.head.map(_serializeTurn).join('\n\n');
    final prompt = _buildSessionPrompt(
      priorSummary: priorSummary,
      conversation: conversation,
    );

    final summary = await _client.chatCompletion(
      messages: [{'role': 'user', 'content': prompt}],
      stream: false,
    );

    if (summary.trim().isEmpty) {
      DebugLog.log('COMPACT-RESULT', '«${session.id}» empty summary');
      return null;
    }
    final trimmed =
        capByTokens(summary, CompactionLimits.summaryCapTokens);

    final newSummaries = [...?ctx?.summaries, trimmed];
    if (newSummaries.length > 8) newSummaries.removeAt(0);
    await session.storage.writeJson(
      session.storage.sessionContextFile(session.id),
      SessionContext(
        summaries: newSummaries,
        recentTurns: result.recent.map((t) => t.toJson()).toList(),
      ).toJson(),
    );
    DebugLog.log(
      'COMPACT-RESULT',
      '«${session.id}» summaryChars=${trimmed.length} '
      'summaryTokens=${estimateTokens(trimmed)} '
      'summaries=${newSummaries.length} '
      'recentTailTokens=${estimateTokens(jsonEncode(result.recent.map((t) => t.toJson()).toList()))}',
    );
    return trimmed;
  }

  /// Compacts the editable profile file when it is over its cap: asks the AI to
  /// rewrite the Markdown shorter, persists it (re-adding the auto header if the
  /// model dropped it), then trims oldest auto bullets if still too big.
  Future<void> compactUserFile(UserProfileFile profile) async {
    final before = profile.content;
    DebugLog.log(
      'COMPACT-START',
      'user.md chars=$before cap=${UserProfileFile.capChars}',
    );
    try {
      final out = await _client.chatCompletion(
        messages: [
          {
            'role': 'user',
            'content':
                '$profileCompactTemplate\n\nCurrent content:\n$before',
          },
        ],
        stream: false,
      );
      var trimmed = out.trim();
      if (trimmed.isEmpty) return;
      if (!trimmed.contains(UserProfileFile.autoHeader)) {
        trimmed += '\n\n${UserProfileFile.autoHeader}\n';
      }
      await profile.persist(trimmed);
      DebugLog.log(
        'COMPACT-RESULT',
        'user.md ${before.length}c → ${trimmed.length}c',
      );
    } catch (e) {
      DebugLog.log('COMPACT-ERROR', 'profile: $e');
    } finally {
      await profile.enforceCap();
    }
  }

  /// Walks turns newest→oldest keeping recent turns under [keepTokens] (token
  /// budget, not chars); the rest becomes the summarized head.
  ({List<StoredTurn> head, List<StoredTurn> recent}) _select(
    List<StoredTurn> turns,
    int keepTokens,
  ) {
    var total = 0;
    var cut = turns.length;
    for (var i = turns.length - 1; i >= 0; i--) {
      final size = _turnTokenSize(turns[i]);
      if (total + size > keepTokens) break;
      total += size;
      cut = i;
    }
    return (head: turns.sublist(0, cut), recent: turns.sublist(cut));
  }

  static String _serializeTurn(StoredTurn t) {
    if (t.isAssistant) {
      final extra = <String>[
        for (final v in [t.meta?.notes, t.meta?.suggestions, t.meta?.corrections])
          if (v != null && v.isNotEmpty) v.join(' | '),
      ].where((s) => s.isNotEmpty).join(' ');
      return extra.isEmpty ? '[Assistant]: ${t.text}' : '[Assistant]: ${t.text} ($extra)';
    }
    return '[User]: ${t.text}';
  }

  static int _turnTokenSize(StoredTurn t) => estimateTokens(t.toJson());

  static String _buildSessionPrompt({
    required String? priorSummary,
    required String conversation,
  }) {
    final conv = 'Here is the conversation so far:\n\n'
        '<conversation>\n$conversation\n</conversation>';
    if (priorSummary == null) {
      return [
        conv,
        'Create a new anchored summary from the conversation history in the '
            '<conversation> tags above so a Japanese tutor can continue the '
            'lesson.',
        sessionCompactTemplate,
      ].join('\n\n');
    }
    return [
      conv,
      'Here is the summary of the conversation before the <conversation> '
          'above:\n\n<prior-summary>\n$priorSummary\n</prior-summary>',
      _sessionUpdateInstructions,
      sessionCompactTemplate,
    ].join('\n\n');
  }

  static Future<SessionContext?> _readContext(SessionStore session) async {
    final json = await session.storage
        .readJson(session.storage.sessionContextFile(session.id));
    if (json == null) return null;
    return SessionContext(
      summaries: (json['summaries'] is List)
          ? (json['summaries'] as List).whereType<String>().toList()
          : const [],
      recentTurns: (json['recentTurns'] is List)
          ? (json['recentTurns'] as List)
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList()
          : const [],
    );
  }
}