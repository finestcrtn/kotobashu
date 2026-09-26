import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../debug/debug_log.dart';
import '../llm/llm_provider.dart';

const _localBaseUrl = 'http://127.0.0.1:0/v1';
const _localModel = 'local';

const _onlineBaseUrl = 'https://opencode.ai/zen/v1';
const _onlineModel = 'big-pickle';
const _onlineIdentity = 'kotoba-app';

String _uuid4() {
  final rng = Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _sessionIdFor(String baseUrl, String identity) {
  final digest = sha256.convert(utf8.encode('$baseUrl|$identity'));
  return digest.toString().substring(0, 16);
}

class ProviderError implements Exception {
  final int statusCode;
  final String message;
  ProviderError(this.statusCode, this.message);
  @override
  String toString() => 'ProviderError($statusCode): $message';
}

/// One tool call (or still-accumulating tool call) requested by the model in a
/// step. `arguments` is the raw JSON-string payload accumulated across SSE
/// deltas; parse it with [parsedArguments] when the model is done.
class ChatToolCall {
  const ChatToolCall({
    this.id,
    this.name,
    required this.arguments,
  });

  /// The tool-call id (present once the first delta with an id arrives).
  final String? id;

  /// The tool's function name.
  final String? name;

  /// The raw JSON-encoded argument string (may be partial mid-stream).
  final String arguments;

  Map<String, dynamic>? get parsedArguments {
    try {
      final decoded = jsonDecode(arguments);
      if (decoded is Map<String, dynamic>) return decoded;
      return null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'type': 'function',
        'function': {
          if (name != null) 'name': name,
          'arguments': arguments,
        },
      };
}

/// The output of one model step: the assistant text so far plus any tool calls
/// the model issued. A finished reply has text and no tool calls.
class ChatStep {
  const ChatStep({
    required this.text,
    required this.toolCalls,
    this.rawText,
  });

  final String text;

  /// Text BEFORE thinking-block stripping (kept for the debug console, which
  /// reports how much of a raw reply was reasoning).
  final String? rawText;

  final List<ChatToolCall> toolCalls;

  bool get hasToolCalls => toolCalls.isNotEmpty;

  /// True when the final text is empty and no tool call was fully formed —
  /// either the provider streamed nothing or the turn is a silent tool-call-only
  /// step awaiting its tool results.
  bool get isEmpty => text.isEmpty && toolCalls.isEmpty;
}

/// Accumulates one `delta.tool_calls[index]` across SSE chunks.
class _ToolCallBuilder {
  String? id;
  String? name;
  final StringBuffer arguments = StringBuffer();

  ChatToolCall build() =>
      ChatToolCall(id: id, name: name, arguments: arguments.toString());
}

/// Rebuilds a streamed fragment into a clean string: keeps surrogate pairs
/// intact even when one is split across two network fragments (otherwise the
/// lone half would render as a U+FFFD "�"), and drops stray U+FFFD
/// replacement characters so they never appear in UI text.
class _SurrogateSafe {
  int? _pendingHigh;

  String push(String fragment) {
    final out = StringBuffer();
    var pending = _pendingHigh;
    for (var i = 0; i < fragment.length; i++) {
      final u = fragment.codeUnitAt(i);
      if (u >= 0xD800 && u <= 0xDBFF) {
        pending = u;
      } else if (u >= 0xDC00 && u <= 0xDFFF) {
        if (pending != null) {
          out.writeCharCode(pending);
          out.writeCharCode(u);
          pending = null;
        }
        // A lone low surrogate has nothing to pair with — drop it.
      } else {
        pending = null;
        if (u != 0xFFFD) out.writeCharCode(u);
      }
    }
    _pendingHigh = pending;
    return out.toString();
  }
}

/// Thrown when a call is cancelled through its [CancelToken]. NOT a failure:
/// callers (the hidden tools) return quietly and the request is never retried.
class LlmCancelledException implements Exception {
  const LlmCancelledException();
  @override
  String toString() => 'LlmCancelledException';
}

/// Cancellation handle for one in-flight [LlmClient] call.
///
/// [cancel] aborts the underlying HTTP request, which makes the server drop the
/// task and release its generation slot — measured on the real llama-server: a
/// call abandoned mid-flight delayed the next request by ~10 s, the same call
/// aborted at 1.5 s let the next request through in ~1.5 s. That is the whole
/// point: the hidden tools are single-shot, so an abandoned one is pure latency
/// tax on the user's next message.
///
/// Safe to call before the request exists (the later attach aborts at once) and
/// idempotent afterwards. Calls made without a token behave exactly as before.
class CancelToken {
  HttpClientRequest? _request;
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _request?.abort();
    _request = null;
  }

  /// Internal: bind the request as soon as it exists.
  void _attach(HttpClientRequest request) {
    if (_cancelled) {
      request.abort();
      return;
    }
    _request = request;
  }
}

/// Thin OpenAI-compatible transport to the embedded local llama.cpp server.
///
/// Speaks `POST {baseUrl}/chat/completions` and parses either the SSE
/// (`data:` lines) or non-streaming JSON reply. Kept behind one class so the
/// provider can be swapped without touching the brain, sessions or UI.
class LlmClient {
  LlmClient({
    String? baseUrl,
    String? model,
    this.online = false,
    this.streaming = true,
    this.temperature = 0.4,
    this.topP = 0.9,
    this.topK = 40,
    this.minP = 0.05,
    this.presencePenalty,
    this.repeatPenalty = 1.1,
    this.maxTokens = 512,
    this.apiKey,
  })  : baseUrl = baseUrl ?? (online ? _onlineBaseUrl : _localBaseUrl),
        model = model ?? (online ? _onlineModel : _localModel);

  /// Mutable so the app can point the client at the active provider/server.
  String baseUrl;
  String model;

  /// API key for the active online provider (e.g. OpenRouter). When set, sent
  /// as `Authorization: Bearer <key>`. When the online fallback (OpenCode Zen)
  /// has no key, its free tier rejects with `FreeTierError`.
  String? apiKey;

  /// When true, this targets the online OpenCode free tier and sends the
  /// OpenCode CLI-identity headers it requires; when false it targets the local
  /// llama-server and sends only content-type/accept. Defaults to local so
  /// existing offline behavior is unchanged.
  bool online;

  /// Active API format (from provider config). Defaults to chatCompletions.
  ApiFormat apiFormat = ApiFormat.chatCompletions;

  /// Callback fired when a rate limit error (429) is detected.
  /// The app uses this to rotate to the next provider. Called synchronously
  /// so rotation completes before the retry loop continues.
  void Function()? onRateLimited;

  /// Configure this client from an LlmProvider. Overrides baseUrl, model,
  /// apiKey, and apiFormat. baseUrl is set to the provider's base URL (without
  /// the path) since the client appends /chat/completions itself.
  void configureProvider(LlmProvider provider) {
    baseUrl = provider.baseUrl.replaceAll(RegExp(r'/+$'), '');
    model = provider.activeModel;
    apiKey = provider.apiKey.isNotEmpty ? provider.apiKey : null;
    apiFormat = provider.apiFormat;
    online = true;
  }

  /// When false, streaming is disabled and requests use non-streaming chat
  /// completions (the embedded llama.cpp server's streaming path emits no
  /// content, so local mode runs non-streaming for a reliable text reply).
  bool streaming = true;

  /// Stable per-conversation session id (used by the online tier for prompt
  /// caching / rate-limit identity); local mode ignores it.
  String get sessionId => _sessionIdFor(baseUrl, _onlineIdentity);

  /// Sampling parameters, sent in the request body when non-null.
  ///
  /// Defaults follow Gemma 4's best practices (temperature 1.0, top_p 0.95,
  /// top_k 64, no presence penalty). `max_tokens` defaults to 512 so a
  /// thinking model has room to finish reasoning plus the answer; the reply is
  /// stripped of the thinking block by [_cleanReply]. Set any field to null to
  /// omit it from the request.
  double? temperature;
  double? topP;
  int? topK;
  double? minP;
  double? presencePenalty;
  double? repeatPenalty;
  int? maxTokens;

  /// Builds the sampling block for a request body. [temperature]/[maxTokens]
  /// override the instance values for ONE call without mutating them — the
  /// hidden tools use this so they no longer save/set/restore the shared
  /// `client.temperature` around their call, which used to race the main
  /// reply's own sampling.
  Map<String, Object?> _sampling({double? temperature, int? maxTokens}) {
    final t = temperature ?? this.temperature;
    final m = maxTokens ?? this.maxTokens;
    return {
      if (t != null) 'temperature': t,
      if (topP != null) 'top_p': topP,
      if (topK != null) 'top_k': topK,
      if (minP != null) 'min_p': minP,
      if (presencePenalty != null) 'presence_penalty': presencePenalty,
      if (repeatPenalty != null) 'repeat_penalty': repeatPenalty,
      if (m != null) 'max_tokens': m,
    };
  }

  Map<String, String> _headers({bool stream = true}) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': stream ? 'text/event-stream' : 'application/json',
    };
    if (apiKey != null && apiKey!.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${apiKey!.trim()}';
    }
    // Only add OpenCode-specific headers for the original OpenCode provider.
    if (online && baseUrl.contains('opencode.ai')) {
      headers
        ..['User-Agent'] = 'opencode/1.0.0'
        ..['x-opencode-client'] = 'cli'
        ..['x-opencode-project'] = 'default'
        ..['x-opencode-request'] = _uuid4()
        ..['x-opencode-session'] = sessionId;
    } else if (online) {
      headers['User-Agent'] = 'kotoba/1.0';
    }
    return headers;
  }

  /// Strips Qwen3's thinking scaffolding so callers get clean response text.
  ///
  /// Qwen3 emits a thinking block before the answer; with `/no_think` the block
  /// is empty but the delimiters still appear. They can come as `<think>…</think>`
  /// or a plain `thinking…response` wrapper, so we drop either leading block and
  /// keep only the actual reply.
  static String _cleanReply(String raw) {
    final trimmed = raw.trim();

    // Gemma 4 thought channel: drop everything up to the closing `<channel|>`.
    final gemmaClose = trimmed.indexOf('<channel|>');
    if (gemmaClose >= 0) {
      final afterClose =
          trimmed.substring(gemmaClose + '<channel|>'.length).trim();
      if (afterClose.isNotEmpty) return afterClose;
    }

    // Strip <think>...</think> blocks (Qwen3, LFM, etc.)
    final thinkRe = RegExp(r'<think>[\s\S]*?</think>');
    final cleaned = trimmed.replaceAll(thinkRe, '').trim();
    if (cleaned.isNotEmpty && cleaned != trimmed) return cleaned;

    // Qwen3: ` thinking… response` or `thinking…response` wrapper.
    final thinkOpen = trimmed.indexOf(' thinking');
    if (thinkOpen >= 0) {
      final thinkClose = trimmed.indexOf(' response', thinkOpen);
      if (thinkClose > thinkOpen) {
        return trimmed.substring(thinkClose + ' response'.length).trim();
      }
      return trimmed.substring(0, thinkOpen).trim();
    }

    final t = trimmed.indexOf('thinking');
    if (t >= 0) {
      final r = trimmed.indexOf('response', t + 'thinking'.length);
      if (r > t) {
        return trimmed.substring(r + 'response'.length).trim();
      }
    }
    return trimmed;
  }

  /// Lazy, shared HTTP client so the connection (TCP + TLS for online) is
  /// reused across the whole conversation instead of being recreated per
  /// request. Closed only via [dispose].
  HttpClient? _http;

  HttpClient _lazyClient() => _http ??= (HttpClient()
    ..userAgent = 'opencode/1.0.0' // local llama-server ignores this
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 60)
    ..maxConnectionsPerHost = 4);

  /// Closes the shared connection. Safe to call on app teardown.
  void dispose() {
    _http?.close();
    _http = null;
  }

  /// Whether [error] looks transient (connection/network/rate-limit/server
  /// hiccup) and is worth a retry.
  bool _isTransient(Object? error) {
    if (error is ProviderError) {
      return error.statusCode == 408 ||
          error.statusCode == 429 ||
          error.statusCode >= 500;
    }
    return error is SocketException ||
        error is HttpException ||
        error is TimeoutException;
  }

  /// Logs the full raw model reply (small models' JSON is usually <400 chars;
  /// capped so a runaway reply can't flood the console). Shows the whole
  /// payload — including "reply" and "suggested_reply" — and flags wasted
  /// reasoning/thinking tokens we discard.
  void _logRaw(String raw) {
    final hasThinking = RegExp(r'<channel\|>|thinking|reasoning')
        .hasMatch(raw.toLowerCase());
    final body = raw.length <= 4000
        ? raw
        : '${raw.substring(0, 4000)}\n…[truncated ${raw.length - 4000} chars]';
    DebugLog.log('LLM-RAW',
        'chars=${raw.length} thinking=${hasThinking ? 'yes' : 'no'}\n$body');
  }

  /// [temperature]/[maxTokens] override sampling for THIS call only (no shared
  /// mutation). [cancelToken] aborts the request when cancelled; a cancelled
  /// call throws [LlmCancelledException] and is never retried.
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse('$baseUrl/chat/completions');
    final body = jsonEncode({
      'model': modelOverride ?? model,
      'messages': messages,
      'stream': stream,
      ..._sampling(temperature: temperature, maxTokens: maxTokens),
    });

    DebugLog.log('LLM-HTTP', '$uri model=$model stream=$stream');

    // Retry transient failures (rate limit / server hiccup / connection drop)
    // so the turn isn't lost to a momentary blip.
    const maxAttempts = 2;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(attempt <= 1 ? const Duration(milliseconds: 400) : const Duration(milliseconds: 1200));
      }
      final httpClient = _lazyClient();
      final swConnect = Stopwatch()..start();
      final swTotal = Stopwatch()..start();
      try {
        final request = await httpClient.postUrl(uri);
        cancelToken?._attach(request);
        if (cancelToken?.isCancelled ?? false) {
          throw const LlmCancelledException();
        }
        _headers(stream: stream).forEach(
          (k, v) => request.headers.set(k, v),
        );
        request.add(utf8.encode(body));
        final response = await request.close();
        swConnect.stop();
        DebugLog.log('LLM-TIME', 'connect=${swConnect.elapsedMilliseconds}ms');

        if (response.statusCode != 200) {
          final errorBody = await response.transform(utf8.decoder).join();
          DebugLog.log('LLM-ERR',
              'status=${response.statusCode} model=$model\n$errorBody');
          final err = ProviderError(response.statusCode, errorBody);
          // Fire rate limit callback on 429 (actual rate limit, not network error).
          if (response.statusCode == 429 && onRateLimited != null) {
            onRateLimited!();
          }
          if (!_isTransient(err)) throw err;
          continue;
        }

        if (!stream) {
          final json = jsonDecode(await response
              .transform(utf8.decoder)
              .join()
              .timeout(const Duration(seconds: 60)));
          final content = json['choices'][0]['message']['content'] as String? ?? '';
          swTotal.stop();
          DebugLog.log('LLM-TIME', 'total=${swTotal.elapsedMilliseconds}ms');
          _logRaw(content);
          return _cleanReply(_SurrogateSafe().push(content));
        }

        final buffer = StringBuffer();
        final safe = _SurrogateSafe();
        await for (final line in response
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
          if (!line.startsWith('data: ')) continue;
          final data = line.substring(6).trim();
          if (data == '[DONE]') break;
          try {
            final json = jsonDecode(data) as Map<String, dynamic>;
            final choices = json['choices'] as List?;
            if (choices == null || choices.isEmpty) continue;
            final delta = choices[0]['delta'] as Map<String, dynamic>?;
            if (delta == null) continue;
            final content = delta['content'] as String?;
            if (content != null) buffer.write(safe.push(content));
          } catch (_) {}
        }
        swTotal.stop();
        DebugLog.log('LLM-TIME', 'total=${swTotal.elapsedMilliseconds}ms');
        return _cleanReply(buffer.toString());
      } catch (e) {
        swConnect.stop();
        swTotal.stop();
        // A cancelled call is intentional: surface it and never retry, even
        // though abort surfaces as a transient-looking socket error.
        if (cancelToken?.isCancelled ?? false) {
          throw const LlmCancelledException();
        }
        if (!_isTransient(e)) rethrow;
        DebugLog.log('LLM-TIME', 'attempt=$attempt failed=${swTotal.elapsedMilliseconds}ms err=$e');
      }
    }
    throw StateError('LLM request failed after $maxAttempts attempts');
  }

  Stream<String> chatCompletionStream({
    required List<Map<String, dynamic>> messages,
    String? modelOverride,
  }) async* {
    final uri = Uri.parse('$baseUrl/chat/completions');
    final body = jsonEncode({
      'model': modelOverride ?? model,
      'messages': messages,
      'stream': true,
      ..._sampling(),
    });

    DebugLog.log('LLM-HTTP', '$uri model=$model stream=true');

    final httpClient = _lazyClient();
    final swTotal = Stopwatch()..start();
    final request = await httpClient.postUrl(uri);
    _headers(stream: true).forEach(
      (k, v) => request.headers.set(k, v),
    );
    request.add(utf8.encode(body));
    final response = await request.close();

    if (response.statusCode != 200) {
      final errorBody = await response.transform(utf8.decoder).join();
      DebugLog.log('LLM-ERR',
          'status=${response.statusCode} model=$model\n$errorBody');
      throw ProviderError(response.statusCode, errorBody);
    }

    final safe = _SurrogateSafe();
    final swFirst = Stopwatch()..start();
    var firstYielded = false;
    await for (final line in response
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      if (!line.startsWith('data: ')) continue;
      final data = line.substring(6).trim();
      if (data == '[DONE]') break;
      try {
        final json = jsonDecode(data) as Map<String, dynamic>;
        final choices = json['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final delta = choices[0]['delta'] as Map<String, dynamic>?;
        if (delta == null) continue;
        final content = delta['content'] as String?;
        if (content != null) {
          if (!firstYielded) {
            firstYielded = true;
            DebugLog.log('LLM-FIRST', '${swFirst.elapsedMilliseconds}ms');
          }
          yield safe.push(content);
        }
      } catch (_) {}
    }
    swTotal.stop();
    DebugLog.log('LLM-TIME', 'total=${swTotal.elapsedMilliseconds}ms');
  }

  /// One model *step* — the unit the agent loop runs. Streams the response
  /// (calling [onText] with each content delta so the caller can feed speech),
  /// accumulates any `delta.tool_calls`, and returns the finished step.
  ///
  /// When [streaming] is enabled but the server actually returns nothing (a
  /// known llama-server quirk), the step falls back to a non-streaming request
  /// so the reply or tool call is never lost.
  Future<ChatStep> step({
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  }) async {
    if (tools != null && tools.isNotEmpty) {
      DebugLog.log(
        'LLM-TOOLS',
        tools.map((t) => (t['function'] as Map?)?['name'] as String? ?? '?').join(', '),
      );
    }
    const maxAttempts = 2;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(
          attempt <= 1
              ? const Duration(milliseconds: 400)
              : const Duration(milliseconds: 1200),
        );
      }

      try {
        if (streaming) {
          final step = await _stepStream(messages, tools, onText);
          // Empty stream → non-streaming fallback (like the old session-level
          // fallback) so a provider that refuses to stream never loses a turn.
          if (step.text.isNotEmpty || step.toolCalls.isNotEmpty) return step;
          DebugLog.log('LLM-RES', '«» (stream empty → non-streaming fallback)');
        }
        return await _stepNonStream(messages, tools, onText);
      } catch (e) {
        if (!_isTransient(e)) rethrow;
        DebugLog.log(
          'LLM-TIME',
          'attempt=$attempt failed=${e.toString()}',
        );
      }
    }
    throw StateError('LLM step failed after $maxAttempts attempts');
  }

  Future<ChatStep> _stepStream(
    List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  ) async {
    final uri = Uri.parse('$baseUrl/chat/completions');
    final body = jsonEncode({
      'model': model,
      'messages': messages,
      'stream': true,
      ..._sampling(),
      if (tools != null && tools.isNotEmpty) 'tools': tools,
    });

    DebugLog.log(
      'LLM-HTTP',
      '$uri model=$model stream=true tools=${tools?.length ?? 0}',
    );

    final httpClient = _lazyClient();
    final swTotal = Stopwatch()..start();
    final request = await httpClient.postUrl(uri);
    _headers(stream: true).forEach(
      (k, v) => request.headers.set(k, v),
    );
    request.add(utf8.encode(body));
    final response = await request.close();

    if (response.statusCode != 200) {
      final errorBody = await response.transform(utf8.decoder).join();
      DebugLog.log(
        'LLM-ERR',
        'status=${response.statusCode} model=$model\n$errorBody',
      );
      throw ProviderError(response.statusCode, errorBody);
    }

    return _readStepFromSse(response, onText: onText, sw: swTotal);
  }

  Future<ChatStep> _stepNonStream(
    List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? tools,
    void Function(String textDelta)? onText,
  ) async {
    final uri = Uri.parse('$baseUrl/chat/completions');
    final body = jsonEncode({
      'model': model,
      'messages': messages,
      'stream': false,
      ..._sampling(),
      if (tools != null && tools.isNotEmpty) 'tools': tools,
    });

    DebugLog.log(
      'LLM-HTTP',
      '$uri model=$model stream=false tools=${tools?.length ?? 0}',
    );

    final httpClient = _lazyClient();
    final swTotal = Stopwatch()..start();
    final request = await httpClient.postUrl(uri);
    _headers(stream: false).forEach(
      (k, v) => request.headers.set(k, v),
    );
    request.add(utf8.encode(body));
    final response = await request.close();

    if (response.statusCode != 200) {
      final errorBody = await response.transform(utf8.decoder).join();
      swTotal.stop();
      DebugLog.log(
        'LLM-ERR',
        'status=${response.statusCode} model=$model\n$errorBody',
      );
      throw ProviderError(response.statusCode, errorBody);
    }

    final json = jsonDecode(await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 60)));
    final message = (json['choices'] is List &&
            (json['choices'] as List).isNotEmpty)
        ? (json['choices'][0]['message'] as Map<String, dynamic>? ?? {})
        : const <String, dynamic>{};

    final safe = _SurrogateSafe();
    final rawContent = (message['content'] as String?) ?? '';
    final content = _cleanReply(safe.push(rawContent));

    final calls = <ChatToolCall>[];
    final tcs = message['tool_calls'];
    if (tcs is List) {
      for (final tc in tcs) {
        if (tc is! Map) continue;
        final fn = tc['function'];
        calls.add(ChatToolCall(
          id: tc['id'] as String?,
          name: fn is Map ? fn['name'] as String? : null,
          arguments: fn is Map ? (fn['arguments'] as String? ?? '') : '',
        ));
      }
    }

    swTotal.stop();
    DebugLog.log('LLM-TIME', 'total=${swTotal.elapsedMilliseconds}ms');
    _logRaw(rawContent);
    onText?.call(content);
    final step = ChatStep(text: content, toolCalls: calls, rawText: rawContent);
    _logStep(step);
    return step;
  }

  /// Parses an SSE stream into a [ChatStep], invoking [onText] per content
  /// delta. Separated so the partially-parsed reply aggregate can stay private.
  Future<ChatStep> _readStepFromSse(
    HttpClientResponse response, {
    required void Function(String textDelta)? onText,
    required Stopwatch sw,
  }) async {
    final safe = _SurrogateSafe();
    final text = StringBuffer();
    String? rawText;
    final swFirst = Stopwatch()..start();
    var firstYielded = false;
    var chunkCount = 0;
    final toolCalls = <int, _ToolCallBuilder>{};

    await for (final line in response
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      if (!line.startsWith('data: ')) continue;
      final data = line.substring(6).trim();
      if (data == '[DONE]') break;
      try {
        final json = jsonDecode(data) as Map<String, dynamic>;
        final choices = json['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final delta = choices[0]['delta'] as Map<String, dynamic>?;
        if (delta == null) continue;

        final content = delta['content'] as String?;
        if (content != null && content.isNotEmpty) {
          if (!firstYielded) {
            firstYielded = true;
            DebugLog.log('LLM-FIRST', '${swFirst.elapsedMilliseconds}ms');
          }
          rawText = (rawText ?? '') + content;
          final clean = safe.push(content);
          text.write(clean);
          chunkCount++;
          onText?.call(clean);
        }

        final tcs = delta['tool_calls'];
        if (tcs is List) {
          for (final tc in tcs) {
            if (tc is! Map) continue;
            final idx = tc['index'] as int? ?? 0;
            final builder = toolCalls.putIfAbsent(idx, () => _ToolCallBuilder());
            final id = tc['id'] as String?;
            if (id != null && id.isNotEmpty) builder.id = id;
            final fn = tc['function'] as Map?;
            if (fn != null) {
              final name = fn['name'] as String?;
              if (name != null && name.isNotEmpty) builder.name = name;
              final args = fn['arguments'] as String?;
              if (args != null && args.isNotEmpty) builder.arguments.write(args);
            }
          }
        }
      } catch (_) {}
    }

    sw.stop();
    DebugLog.log('LLM-TIME', 'total=${sw.elapsedMilliseconds}ms');
    _logRaw(rawText ?? text.toString());

    final sorted = toolCalls.keys.toList()..sort();
    final chalkCalls = <ChatToolCall>[
      for (final idx in sorted) toolCalls[idx]!.build(),
    ];
    final step = ChatStep(
      text: _cleanReply(text.toString()),
      rawText: rawText,
      toolCalls: chalkCalls,
    );
    _logStep(step, chunkCount: chunkCount);
    return step;
  }

  /// Logs what the model actually sent back for a finished step — the reply
  /// text (cleaned) and any tool calls — so the console shows responses, not
  /// just requests.
  void _logStep(ChatStep step, {int chunkCount = 0}) {
    DebugLog.log(
      'LLM-STEP',
      'text=${step.text.length} chars chunkCount=$chunkCount '
      'toolCalls=${step.toolCalls.length}',
    );
    if (step.toolCalls.isNotEmpty) {
      DebugLog.pretty('LLM-TOOL-CALLS', [
        for (final t in step.toolCalls)
          {'id': t.id, 'name': t.name, 'arguments': t.arguments},
      ]);
    }
    if (step.text.isNotEmpty) {
      DebugLog.log('LLM-RES', '«${step.text}»');
    } else if (step.toolCalls.isNotEmpty) {
      DebugLog.log('LLM-RES', '«» (tool-call-only step, awaiting execution)');
    } else {
      DebugLog.log('LLM-RES', '«» (empty)');
    }
  }
}
