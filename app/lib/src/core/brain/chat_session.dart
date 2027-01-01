import 'context_budget.dart';
import 'llm_client.dart';
import '../prompts/prompt_system.dart';
import 'token_estimate.dart';

/// Simple conversation history. Brain manages messages directly.
class ChatSession {
  ChatSession({
    required this.client,
    this.systemPrompt = PromptRegistry.masterBase,
  });

  final LlmClient client;
  String systemPrompt;
  final List<Map<String, dynamic>> _messages = [];

  List<Map<String, dynamic>> get messages => List.unmodifiable(_messages);
  int get messageCount => _messages.length;

  void truncateTo(int count) {
    if (count < 0) count = 0;
    if (count >= _messages.length) return;
    _messages.removeRange(count, _messages.length);
  }

  void loadContext(List<Map<String, dynamic>> context) {
    _messages..clear()..addAll(context);
  }

  void reset() {
    _messages.clear();
  }

  void recordReply(String text) {
    _messages.add({'role': 'assistant', 'content': text});
  }

  /// Records the user's turn.
  ///
  /// If the history already ends on a user turn, the two are **merged** rather
  /// than appended, because chat templates expect alternating roles. In normal
  /// live use this cannot happen (a user turn is always recorded after a reply),
  /// so it is a no-op there. It fires after a *resumed* session whose last turn
  /// was never answered — the app can be closed between appending the user turn
  /// and persisting the reply — and it keeps that unanswered question in the
  /// context instead of silently dropping it.
  void addUserMessage(String text) {
    if (_messages.isNotEmpty && _messages.last['role'] == 'user') {
      _messages[_messages.length - 1] = {
        'role': 'user',
        'content': '${_messages.last['content']}\n\n$text',
      };
      return;
    }
    _messages.add({'role': 'user', 'content': text});
  }

  /// What a [compactIfNeeded] pass decided (for logging/tests).
  CompactionReport? lastCompaction;

  /// Drops the OLDER half of the history when the request is close to the
  /// context window, keeping the latest half. No LLM, no summarisation, no
  /// prompt change — see `context_budget.dart`.
  ///
  /// [fixedTokens] is the non-droppable overhead: the system prompt's own
  /// tokens plus the room reserved for the reply. Returns null when the history
  /// already fits.
  ///
  /// Also restores role alternation: chat templates expect the history to open
  /// with a user turn, so any leading `assistant` message left behind by the
  /// cut is dropped. Without this a compaction could hand the model an orphan
  /// reply and small models respond badly to that.
  CompactionReport? compactIfNeeded({
    required int limit,
    required int fixedTokens,
    double threshold = kCompactionThreshold,
  }) {
    if (_messages.isEmpty) {
      lastCompaction = null;
      return null;
    }
    int tokenOf(Map<String, dynamic> m) => estimateTokens(m['content'] ?? '');

    // Captured BEFORE the mutation, for the report.
    final messagesBefore = _messages.length;
    final tokensBefore = totalTokens(
      history: _messages,
      fixedTokens: fixedTokens,
      tokenOf: tokenOf,
    );
    if (!needsCompaction(
      history: _messages,
      limit: limit,
      fixedTokens: fixedTokens,
      threshold: threshold,
      tokenOf: tokenOf,
    )) {
      lastCompaction = null;
      return null;
    }

    var kept = compactHistory(
      history: _messages,
      limit: limit,
      fixedTokens: fixedTokens,
      threshold: threshold,
      tokenOf: tokenOf,
    );
    // Drop leading assistant turns left by the cut.
    var lead = 0;
    while (lead < kept.length && kept[lead]['role'] == 'assistant') {
      lead++;
    }
    if (lead > 0) {
      kept = kept.sublist(lead);
    }
    // Never end up with nothing: keep the newest message even if the
    // alternation pass emptied the slice.
    if (kept.isEmpty) {
      kept = [_messages.last];
    }

    final messagesAfter = kept.length;
    if (messagesAfter >= messagesBefore) {
      lastCompaction = null;
      return null;
    }
    final tokensAfter = totalTokens(
      history: kept,
      fixedTokens: fixedTokens,
      tokenOf: tokenOf,
    );
    _messages
      ..clear()
      ..addAll(kept);
    lastCompaction = CompactionReport(
      compacted: true,
      tokensBefore: tokensBefore,
      tokensAfter: tokensAfter,
      messagesBefore: messagesBefore,
      messagesAfter: messagesAfter,
    );
    return lastCompaction;
  }
}
