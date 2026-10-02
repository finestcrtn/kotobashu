import 'chat_session.dart';
import 'context_budget.dart';
import 'llm_client.dart';
import 'output/json_reply.dart';
import 'prompts/prompts.dart';
import 'token_estimate.dart';
import '../debug/debug_log.dart';

class SorryError implements Exception {
  const SorryError(this.message);
  final String message;
  @override
  String toString() => message;
}

String sanitizeSpeech(String raw) {
  final noMarkers = stripWireMarkers(raw);
  final withoutCraft = noMarkers.replaceAll(RegExp(r'[*_~`#]'), '');
  final buf = StringBuffer();
  for (final r in withoutCraft.runes) {
    if ((r >= 0x1F000 && r <= 0x1FAFF) ||
        (r >= 0x2600 && r <= 0x27BF) ||
        r == 0xFE0F || r == 0x200D) continue;
    buf.writeCharCode(r);
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

class AssistantTurn {
  const AssistantTurn({
    required this.speakText,
    this.raw,
    this.hasCorrection = false,
    this.suggestedReplies = const [],
    this.repeatedThenCorrected = false,
  });
  final String speakText;
  final String? raw;
  final bool hasCorrection;
  final List<String> suggestedReplies;

  /// True when the model emitted a near-verbatim copy of an earlier reply and
  /// the brain re-generated it with an anti-repetition nudge (see [Brain.send]).
  final bool repeatedThenCorrected;
}

/// The brain: sends user message via non-streaming, gets JSON response, parses it.
/// No tools, no retries, no streaming. Fast and simple.
/// Thrown when a turn finishes after the user has moved on -- typically because
/// they undid the message while it was still generating.
///
/// Distinct from every other failure on purpose: the reply exists and is
/// perfectly good, it is simply for a conversation that no longer exists. It
/// must be dropped without being recorded, spoken, or shown.
class StaleTurnException implements Exception {
  const StaleTurnException([this.why = '']);
  final String why;
  @override
  String toString() => 'StaleTurnException($why)';
}

class Brain {
  Brain({
    LlmClient? client,
    String? systemPrompt,
  }) : _session = ChatSession(
          client: client ?? LlmClient(),
          systemPrompt: systemPrompt ?? masterPrompt,
        ) {
    // Disable streaming — the local model doesn't stream well.
    _session.client.streaming = false;
    _rememberPromptExamples(_session.systemPrompt);
  }

  final ChatSession _session;
  int _sendSeq = 0;

  /// Last few accepted speech texts, newest last — used by the repetition
  /// guard to catch the small model copying its own earlier line.
  final List<String> _recentSpeeches = [];

  /// "reply" values quoted in the system prompt (the FORMAT example) — copied
  /// verbatim by the model when it stalls; treated like an earlier line.
  final List<String> _promptExampleReplies = [];

  /// Lower-folds text for repetition comparison: case + punctuation stripped
  /// so "Alright, let's pick…" vs "Let's pick…" compare as the same line.
  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  void _rememberPromptExamples(String prompt) {
    _promptExampleReplies..clear();
    final re = RegExp(r'"reply"\s*:\s*"((?:[^"\\]|\\.)*)"');
    for (final m in re.allMatches(prompt)) {
      final v = m.group(1);
      if (v != null && v.isNotEmpty && !v.contains('<')) {
        _promptExampleReplies.add(v);
      }
    }
  }

  /// True when [candidate] repeats an earlier line (including the prompt's
  /// example) closely enough to be a degeneration loop, not a coincidence.
  bool _isRepeat(String candidate) {
    final nc = _fold(candidate);
    if (nc.length < 10) return false; // too short to judge
    for (final prev in [..._recentSpeeches, ..._promptExampleReplies]) {
      final np = _fold(prev);
      if (np.length < 10) continue;
      if (nc == np) return true;
      // One is a (folded) substring of the other — e.g. a re-proposed scenario
      // with an "Alright," prefix. Require a real overlap so short echoes like
      // "Really?" don't trip it.
      if (nc.contains(np) && np.length >= 15) return true;
      if (np.contains(nc) && nc.length >= 15) return true;
    }
    return false;
  }

  LlmClient get client => _session.client;

  /// What the most recent [send] did about context pressure: null when no
  /// compaction was needed, otherwise the report. Diagnostics/tests only.
  CompactionReport? get lastCompaction => _session.lastCompaction;

  /// How full the context is right now, measured exactly the way the compaction
  /// rule measures it. Read by the temporary context meter and by tests.
  ContextUsage get contextUsage => measureUsage(
        history: _session.messages,
        fixedTokens: _fixedTokens,
        limit: contextLimit,
        threshold: compactionThreshold,
        tokenOf: (m) => estimateTokens(m['content'] ?? ''),
      );

  /// Context window the request must fit in. Set by the app to the local
  /// server's window (or the cloud provider's larger one) so the history is
  /// compacted BEFORE the server would reject the request.
  int contextLimit = kLocalContextTokens;

  /// Fraction of [contextLimit] the history may fill before compaction fires.
  double compactionThreshold = kCompactionThreshold;

  /// Token overhead compaction may not reclaim: the system prompt plus the room
  /// reserved for this turn's reply.
  int get _fixedTokens =>
      estimateTokens(_session.systemPrompt) + (_session.client.maxTokens ?? 512);

  /// Drops the older half of the history when the request approaches
  /// [contextLimit]. No LLM involved — pure truncation, invisible to the user,
  /// and the very next turn is nowhere near the limit. See
  /// `context_budget.dart`.
  void _compactIfNeeded() {
    final report = _session.compactIfNeeded(
      limit: contextLimit,
      fixedTokens: _fixedTokens,
      threshold: compactionThreshold,
    );
    if (report != null) {
      DebugLog.log(
        'BRAIN-CTX',
        '$report limit=$contextLimit '
            'threshold=${compactionThreshold.toStringAsFixed(2)}',
      );
    }
  }

  void setSystemPrompt(String prompt) {
    _session.systemPrompt = prompt;
    _rememberPromptExamples(prompt);
  }
  void setCurrentMode(String mode) {}

  /// Puts a persisted conversation BACK INTO the brain, replacing whatever is
  /// there. This is what makes a reopened (or switched-to) session remember
  /// itself: without it the transcript is only ever shown, never sent, and the
  /// model starts every reply as if it had just met the user.
  ///
  /// [context] is the raw API message list (see `contextFromTurns`). It is
  /// loaded verbatim — compaction still runs before the next request, so a
  /// long history is trimmed then, not here, which keeps the transcript the
  /// single source of truth.
  ///
  /// The repeat guard's memory is seeded from the restored tail too, so the
  /// model cannot copy a reply it gave before the app was closed.
  void restoreContext(List<Map<String, dynamic>> context) {
    _session.loadContext(context);
    _recentSpeeches
      ..clear()
      ..addAll(
        context
            .where((m) => m['role'] == 'assistant')
            .map((m) => sanitizeSpeech(m['content'] ?? ''))
            .where((t) => t.isNotEmpty),
      );
    if (_recentSpeeches.length > 4) {
      _recentSpeeches.removeRange(0, _recentSpeeches.length - 4);
    }
    DebugLog.log(
      'BRAIN-RESTORE',
      'messages=${_session.messageCount} tokens=${_session.messages.fold<int>(0, (sum, m) => sum + estimateTokens(m['content'] ?? ''))}',
    );
  }

  /// Sends a user message and returns the parsed reply.
  /// Non-streaming only. No retries. No tool loop.
  ///
  /// [isStale] is polled while this is in flight. The undo button bumps the
  /// generation, so a turn the user has taken back is abandoned mid-flight: it
  /// never speaks, never reaches the UI, and -- the part that actually matters --
  /// leaves nothing behind in the model's memory. Checked in here rather than by
  /// the caller, because by the time `send` returns the reply has already been
  /// recorded and streamed, so a caller-side check is too late to undo either.
  Future<AssistantTurn> send(
    String text, {
    String? preload,
    void Function(String partialSpeak)? onSpeak,
    bool Function()? isStale,
  }) async {
    final before = _session.messageCount;
    final sendId = ++_sendSeq;
    DebugLog.log('BRAIN-TURN', '#$sendId «$text»');

    try {
      _session.addUserMessage(text);
      _rememberPromptExamples(_session.systemPrompt);

      // Compaction runs AFTER the new user message is recorded (so the newest
      // turn is always inside the budget) and BEFORE the request is built, so
      // what leaves the app is already trimmed. No LLM, no UI, no await.
      _compactIfNeeded();

      // Build API messages with optional preload
      final apiMessages = <Map<String, dynamic>>[
        {'role': 'system', 'content': _session.systemPrompt},
        ..._session.messages,
      ];
      if (preload != null && preload.isNotEmpty && apiMessages.isNotEmpty) {
        final last = apiMessages[apiMessages.length - 1];
        if (last['role'] == 'user') {
          apiMessages[apiMessages.length - 1] = {
            'role': 'user',
            'content': '$preload\n\n${last['content'] ?? ''}',
          };
        }
      }

      // Log the exact system prompt (master prompt) sent this turn so edits
      // to references/master.md are verifiable in the debug console.
      final sysContent = apiMessages.isNotEmpty
          ? (apiMessages.first['content'] as String? ?? '')
          : '';
      DebugLog.log('LLM-SYS',
          'chars=${sysContent.length}\n$sysContent');
      DebugLog.log('LLM-REQ', 'messages=${apiMessages.length} (non-streaming)');
      DebugLog.log('LLM-CTX',
          'everything LLM-A was given:\n${apiMessages.map((m) => '[${m['role']}] ${m['content']}').join('\n')}');

      var rawReply = await _session.client.chatCompletion(
        messages: apiMessages,
        stream: false,
      );

      if (rawReply.trim().isEmpty) {
        throw const SorryError('Sorry');
      }
      // Cheap first check, before the repeat-guard retries below: no point
      // regenerating for a conversation the user has already taken back.
      if (isStale?.call() == true) {
        _session.truncateTo(before);
        throw const StaleTurnException('reply arrived after the turn was undone');
      }

      // Pure-text pipeline (Phase 9): the raw model output IS the speech. No
      // JSON, no parse, no suggested_reply from the model — the suggestion is
      // produced by the separate LLM-B flip tool after this turn.
      var reply = sanitizeSpeech(rawReply);

      if (reply.trim().isEmpty) {
        throw const SorryError('Sorry');
      }

      // Repetition guard: small models anchor on their own previous assistant
      // line and copy it verbatim (the raw JSON is in history, so the copy is
      // trivial). When detected, re-generate with a corrective nudge and a
      // hotter temperature to break the loop. Never let a repeated reply reach
      // the user or the model's memory untouched.
      var repeatedThenCorrected = false;
      var guardAttempts = 0;
      while (_isRepeat(reply) && guardAttempts < 2) {
        guardAttempts++;
        repeatedThenCorrected = true;
        DebugLog.log('BRAIN-REP',
            '#$sendId attempt=$guardAttempts repeat-flagged «$reply»');
        final userForNudge = text.length > 200
            ? '${text.substring(0, 200)}…'
            : text;
        final nudge = <Map<String, dynamic>>[
          {
            'role': 'system',
            'content': 'You just repeated an earlier reply almost '
                'word-for-word. The user\u2019s latest message is: '
                '«$userForNudge». Produce a completely NEW reply that answers '
                'it and moves the conversation forward. Do NOT copy or reuse '
                'any previous reply of yours.',
          },
        ];
        final savedTemp = _session.client.temperature;
        _session.client.temperature = 1.0;
        try {
          rawReply = await _session.client.chatCompletion(
            messages: [...apiMessages, ...nudge],
            stream: false,
          );
        } finally {
          _session.client.temperature = savedTemp;
        }
        if (rawReply.trim().isEmpty) break;
        reply = sanitizeSpeech(rawReply);
        if (reply.trim().isEmpty) break;
      }
      if (guardAttempts > 0) {
        DebugLog.log('BRAIN-REP',
            '#$sendId accepted after $guardAttempts retries «$reply»');
      }

      // The authoritative check, immediately before the turn becomes visible to
      // anyone: streamed to the UI, and written into the model's memory.
      //
      // Both of those used to happen and only THEN be checked by the caller, which
      // meant an undone turn still polluted the context and its reply was still
      // shown -- the user saw the answer to the message they had just deleted,
      // then saw it replaced. The context box read one message higher than the
      // screen for the same reason.
      if (isStale?.call() == true) {
        _session.truncateTo(before);
        throw const StaleTurnException('discarded before publishing');
      }
      onSpeak?.call(reply);
      _session.recordReply(rawReply);
      _recentSpeeches.add(reply);
      if (_recentSpeeches.length > 4) _recentSpeeches.removeAt(0);
      DebugLog.log('BRAIN-REPLY', '#$sendId «$reply»');
      DebugLog.log('BRAIN-PARSE',
          '#$sendId speech=${reply.length}c'
          '${repeatedThenCorrected ? ' repeat-guard=yes' : ''}');

      return AssistantTurn(
        speakText: reply,
        raw: rawReply,
        repeatedThenCorrected: repeatedThenCorrected,
      );
    } catch (e) {
      _session.truncateTo(before);
      DebugLog.log('BRAIN-SORRY', '#$sendId $e');
      rethrow;
    }
  }

  /// Records an assistant turn the APP authored, exactly as if the model had
  /// produced it — the model must believe it asked the question, because that is
  /// what makes the user's answer a reply rather than a cold prompt.
  ///
  /// Used by the random-topic opener, which is the one place the app speaks in
  /// the model's voice. Everything downstream is then an ordinary turn: the
  /// user's answer goes through [send] and the model replies as usual.
  void recordAppAssistantTurn(String text) {
    _session.recordReply(text);
    _recentSpeeches.add(sanitizeSpeech(text));
    if (_recentSpeeches.length > 4) _recentSpeeches.removeAt(0);
    DebugLog.log('BRAIN-OPENER', 'app turn recorded: ${text.length}c');
  }

  void reset() {
    _session.reset();
    _recentSpeeches.clear();
  }
  List<Map<String, dynamic>> get messages => _session.messages;

  Future<String> sendBare(String text, {
    void Function(String partial)? onSpeak,
  }) async {
    final before = _session.messageCount;
    try {
      _session.addUserMessage(text);
      _compactIfNeeded();
      final apiMessages = <Map<String, dynamic>>[
        {'role': 'system', 'content': _session.systemPrompt},
        ..._session.messages,
      ];
      final reply = await _session.client.chatCompletion(
        messages: apiMessages,
        stream: false,
      );
      onSpeak?.call(reply);
      _session.recordReply(reply);
      return reply;
    } catch (e) {
      _session.truncateTo(before);
      rethrow;
    }
  }
}
