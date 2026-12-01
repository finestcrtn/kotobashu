// Context-window budgeting and compaction (Phase 14) — pure logic, no LLM.
//
// The app kept sending the ENTIRE history to the model every turn
// (Brain.send() prepends the system prompt to all of ChatSession's messages),
// so a long conversation grew until the server rejected the request. This file
// holds the decision: whether the history is near the window, and which
// messages to keep when it is.
//
// Design (deliberately the simplest thing that works, per the requirement):
//   * NO LLM call, NO summarisation, NO new prompt. Pure truncation.
//   * When the history crosses the trigger, keep the LATEST HALF of the
//     messages and drop the older half — so a conversation sitting at ~100% of
//     the window comes back to ~50% and the next turn is far from the limit
//     again.
//   * If the latest half still does not fit (a single enormous message), keep
//     dropping the oldest until it does, but never drop the newest message —
//     losing the turn the user just sent is worse than one over-long request.
//   * The system prompt is NOT part of the history and is never touched; it is
//     accounted for separately as `fixedTokens` (prompt + reserved output).
//
// Everything takes the limit as a parameter so the rules can be tested against
// a tiny synthetic window (a few hundred tokens) instead of a real 8k server.
library;

/// The local llama-server context window, in tokens. Hard-coded on purpose:
/// the old settings slider (4096…32768) is gone. 8192 is the model's native
/// window, so no RoPE scaling is applied and quality is unaffected — the KV
/// cache for it costs ~32 KB, which is noise next to the ~2 GB of weights.
const int kLocalContextTokens = 8192;

/// Android's local model has a different runtime (LiteRT-LM) but the same
/// budgeting rule. Kept separate so an A/B on the phone can change only the
/// Android window without touching desktop behaviour.
const int kAndroidLocalContextTokens = 8192;

/// Budget used for ONLINE providers. Their windows are much larger than the
/// local model's, so a small local-sized budget would throw away conversation
/// the cloud model could still have used. Conservative but not lossy.
const int kOnlineContextTokens = 32768;

/// Fraction of the window the history may occupy before compaction fires.
/// The remaining 20% absorbs the reply being generated, tokenizer drift, and
/// a user's unusually long next message, so a compaction is never immediately
/// followed by an over-limit request.
const double kCompactionThreshold = 0.8;

/// How full the context currently is, for the temporary context meter and for
/// tests. Mirrors exactly what [compactHistory] measures, so the number shown on
/// screen is the number the compaction rule acts on.
class ContextUsage {
  const ContextUsage({
    required this.limit,
    required this.threshold,
    required this.fixedTokens,
    required this.historyTokens,
    required this.messageCount,
  });

  final int limit;
  final double threshold;

  /// System prompt + reserved output — not droppable.
  final int fixedTokens;

  /// Everything in the history that would be sent.
  final int historyTokens;
  final int messageCount;

  int get totalTokens => fixedTokens + historyTokens;

  /// The level at which compaction fires.
  int get budget => (limit * threshold).floor();

  /// Fraction of the whole window in use.
  double get windowRatio => limit <= 0 ? 0 : totalTokens / limit;

  /// Fraction of the compaction budget in use; >= 1 means it fires on the next
  /// request.
  double get budgetRatio => budget <= 0 ? 0 : totalTokens / budget;

  /// True when the NEXT request would be compacted.
  bool get willCompact => totalTokens >= budget;

  /// Tokens still available before compaction fires (negative = over).
  int get headroom => budget - totalTokens;

  @override
  String toString() =>
      'ContextUsage(${totalTokens}/$limit, '
      'budget=$budget, messages=$messageCount, willCompact=$willCompact)';
}

/// Measures current usage. [tokenOf] is the per-message estimator — the same
/// one the compaction rule uses.
ContextUsage measureUsage<T>({
  required List<T> history,
  required int fixedTokens,
  required int limit,
  required double threshold,
  required int Function(T) tokenOf,
}) {
  var historyTokens = 0;
  for (final m in history) {
    historyTokens += tokenOf(m);
  }
  return ContextUsage(
    limit: limit,
    threshold: threshold,
    fixedTokens: fixedTokens,
    historyTokens: historyTokens,
    messageCount: history.length,
  );
}

/// What a compaction pass decided, for logging and tests.
class CompactionReport {
  const CompactionReport({
    required this.compacted,
    required this.tokensBefore,
    required this.tokensAfter,
    required this.messagesBefore,
    required this.messagesAfter,
  });

  final bool compacted;
  final int tokensBefore;
  final int tokensAfter;
  final int messagesBefore;
  final int messagesAfter;

  int get droppedMessages => messagesBefore - messagesAfter;

  @override
  String toString() => compacted
      ? 'compacted $messagesBefore->$messagesAfter msgs '
            '($tokensBefore->$tokensAfter tokens)'
      : 'ok $messagesAfter msgs ($tokensBefore tokens)';
}

/// Number of messages a first compaction keeps: the LATEST HALF (rounded up),
/// i.e. the newest `ceil(n / 2)` messages. `n <= 1` keeps what there is.
int keepCountAfterFirstCut(int messageCount) {
  if (messageCount <= 1) return messageCount;
  return (messageCount + 1) ~/ 2;
}

/// Total tokens the request would occupy: fixed overhead (system prompt +
/// reserved output, neither of which is droppable) plus every message.
int totalTokens<T>({
  required List<T> history,
  required int fixedTokens,
  required int Function(T) tokenOf,
}) {
  var total = fixedTokens;
  for (final m in history) {
    total += tokenOf(m);
  }
  return total;
}

/// True when [history] is close enough to [limit] to warrant compaction.
bool needsCompaction<T>({
  required List<T> history,
  required int limit,
  required int fixedTokens,
  required double threshold,
  required int Function(T) tokenOf,
}) {
  final budget = (limit * threshold).floor();
  return totalTokens(
        history: history,
        fixedTokens: fixedTokens,
        tokenOf: tokenOf,
      ) >=
      budget;
}

/// The messages to keep. Returns [history] itself (same contents) when it
/// already fits, otherwise the latest half, trimmed further from the front
/// only if that half alone still does not fit.
///
/// Pure and total: the returned list is always a suffix of [history], and
/// [limit] is never exceeded unless a single message exceeds it on its own —
/// in which case the newest message is still returned.
List<T> compactHistory<T>({
  required List<T> history,
  required int limit,
  required int fixedTokens,
  required double threshold,
  required int Function(T) tokenOf,
}) {
  if (history.isEmpty) return history;
  if (!needsCompaction(
    history: history,
    limit: limit,
    fixedTokens: fixedTokens,
    threshold: threshold,
    tokenOf: tokenOf,
  )) {
    return history;
  }

  final budget = (limit * threshold).floor();
  // First cut: the latest half, as specified.
  var keep = keepCountAfterFirstCut(history.length);
  var tokens = fixedTokens;
  for (final m in history.sublist(history.length - keep)) {
    tokens += tokenOf(m);
  }
  // Safety: the half may still be too big (one huge message, or a very small
  // limit). Drop the oldest remaining until it fits — but always keep at least
  // the newest message.
  while (tokens > budget && keep > 1) {
    keep -= 1;
    tokens = fixedTokens;
    for (final m in history.sublist(history.length - keep)) {
      tokens += tokenOf(m);
    }
  }
  return history.sublist(history.length - keep);
}
