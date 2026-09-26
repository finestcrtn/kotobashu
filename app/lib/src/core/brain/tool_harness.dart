// Lifecycle control for the hidden single-shot tool calls (LLM-B suggestion
// chips, LLM-C translate, LLM-D corrections).
//
// Those three calls are per-turn extras: they only make sense for the message
// the user just sent / is reading. Two things used to go wrong when the user
// moved on while one was in flight:
//
//  1. The result landed late. Each call carried its own epoch counter, and the
//     seams that must retire a tool were not all covered — switching sessions
//     did not bump the suggestion epoch, so a chip generated from the OLD
//     conversation could appear over the NEW one.
//  2. The work kept running. The server runs one generation slot (-np 1), so an
//     abandoned call is latency tax on the next message: measured, the next
//     request waited ~10 s behind an abandoned one, but only ~1.5 s when that
//     call was aborted.
//
// This harness fixes both with one primitive: every tool call holds a
// [CancelToken] (which aborts its HTTP request) and shares a single generation
// counter. [cancelAll] bumps the counter — so every in-flight result is stale
// and gets dropped — and aborts every live request, freeing the server slot at
// once. One call therefore retires the tools at any turn boundary.
library;

import 'llm_client.dart';

/// Owns the lifetime of the hidden tool calls for one chat surface.
///
/// Typical use:
///
/// ```dart
/// final token = harness.start();
/// final gen = harness.generation;
/// try {
///   final result = await someTool(cancelToken: token);
///   if (harness.isStale(gen) || !mounted) return;   // cancelled meanwhile
///   ...
/// } finally {
///   harness.done(token);
/// }
/// ```
///
/// and at any turn boundary (`new message`, `STT start`, `reset`, `new/switch
/// session`, `dispose`): `harness.cancelAll();`
class ToolHarness {
  int _generation = 0;
  final Set<CancelToken> _live = {};

  /// Current generation. Capture it before an await and compare afterwards.
  int get generation => _generation;

  /// How many tool calls are in flight right now (diagnostics/tests).
  int get liveCount => _live.length;

  /// Registers a token for a call that is about to start. Always pair with
  /// [done] in a `finally` so the set cannot leak.
  CancelToken start() {
    final token = CancelToken();
    _live.add(token);
    return token;
  }

  /// Releases a finished call's token.
  void done(CancelToken token) => _live.remove(token);

  /// True when [generation] no longer matches — i.e. the call was cancelled and
  /// its result must be discarded instead of applied to the UI.
  bool isStale(int generation) => generation != _generation;

  /// Retires every in-flight tool call: invalidates their results (generation
  /// bump) and aborts their requests (server slot freed). Idempotent.
  void cancelAll() {
    _generation++;
    for (final token in _live.toList()) {
      token.cancel();
    }
    _live.clear();
  }
}
