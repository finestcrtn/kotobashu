import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_gemma_litertlm/flutter_gemma_litertlm.dart';

import '../brain/context_budget.dart';
import '../debug/debug_log.dart';
import 'android_runtime_diagnostics.dart';

/// Android-only local chat engine.
///
/// Desktop keeps `LocalLlmService` (llama.cpp + GGUF). Android cannot run that
/// binary, so this service hosts Gemma 4 E2B through Google's LiteRT-LM
/// runtime instead. It deliberately exposes the SAME shape the rest of the app
/// already expects from a local engine: a loopback OpenAI-compatible
/// `/v1/chat/completions` endpoint. That means the brain, warmup, streaming,
/// retries, compaction and tool parsing do not learn a second protocol.
///
/// **Thinking is off.** Desktop passes `--reasoning off`; this passes
/// `isThinking: false`, which the LiteRT FFI path translates to
/// `enable_thinking=false` in the conversation config. The reply is also
/// cleaned by `LlmClient` as a safety net (Gemma 4 thought channel).
///
/// Only one session is alive at a time. LiteRT-LM's Android runtime holds one
/// live conversation per model, and a phone has no memory to spare for
/// concurrent KV caches, so turns are serialised through [_serialized].
class AndroidLocalLlmService {
  HttpServer? _server;
  InferenceModel? _model;
  String? _loadedPath;
  bool _initialized = false;
  Future<void> _tail = Future.value();

  bool get isRunning => _server != null && _model != null;

  String? get baseUrl {
    final server = _server;
    if (server == null) return null;
    return 'http://127.0.0.1:${server.port}/v1';
  }

  /// Loads [modelPath] and returns the loopback base URL.
  ///
  /// Reuses the running model when the same file is requested again, because
  /// every turn and every hidden tool calls the provider boot path. A different
  /// path stops the old engine first: two models must never be resident.
  Future<String> start({
    required String modelPath,
    int contextSize = kAndroidLocalContextTokens,
  }) async {
    final running = baseUrl;
    if (running != null && _loadedPath == modelPath) return running;

    await stop();
    await _ensureInitialized();

    DebugLog.log(
      'LLM-ENGINE',
      'Android LiteRT-LM load path=$modelPath ctx=$contextSize',
    );

    // Register the already-downloaded file as the active model. `fromFile`
    // registers the external path and protects it from cleanup; it does NOT
    // copy the 2.59 GB file. `ModelDownloader` remains the owner of the bytes,
    // resume state and hash verification.
    final loadTimer = Stopwatch()..start();
    await FlutterGemma.installModel(
      modelType: ModelType.gemma4,
      fileType: ModelFileType.litertlm,
    ).fromFile(modelPath).install();

    // GPU first, CPU is the package's own fallback. Speculative decoding uses
    // Gemma 4's MTP drafter when the file carries one (our pinned file does);
    // older files ignore the flag.
    final model = await FlutterGemma.getActiveModel(
      maxTokens: contextSize,
      preferredBackend: PreferredBackend.gpu,
      enableSpeculativeDecoding: true,
    );
    loadTimer.stop();

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(
      _handleRequest,
      onError: (Object e) => DebugLog.log('LLM-ENGINE', 'server error: $e'),
    );

    _model = model;
    _loadedPath = modelPath;
    _server = server;

    DebugLog.log(
      'LLM-ENGINE',
      'Android LiteRT-LM ready backend=${model.activeBackend?.name ?? 'unknown'} '
          'url=$baseUrl',
    );
    AndroidRuntimeDiagnostics.log(
      'model_ready backend=${model.activeBackend?.name ?? 'unknown'} '
      'load_ms=${loadTimer.elapsedMilliseconds} context=$contextSize '
      'speculative=true',
    );
    return baseUrl!;
  }

  /// Releases the HTTP server and the native model. Safe to call repeatedly.
  Future<void> stop() async {
    final server = _server;
    final model = _model;
    _server = null;
    _model = null;
    _loadedPath = null;

    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }
    if (model != null) {
      try {
        await model.close();
      } catch (e) {
        DebugLog.log('LLM-ENGINE', 'Android LiteRT-LM close: $e');
      }
    }
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    // Engines are opt-in in flutter_gemma; without this every createModel
    // throws a "register an engine" StateError.
    await FlutterGemma.initialize(inferenceEngines: const [LiteRtLmEngine()]);
    _initialized = true;
  }

  // ---------------------------------------------------------------------------
  // OpenAI-compatible surface
  // ---------------------------------------------------------------------------

  Future<void> _handleRequest(HttpRequest request) async {
    if (request.method != 'POST' ||
        !request.uri.path.endsWith('/chat/completions')) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('not found');
      await request.response.close();
      return;
    }

    late final Map<String, dynamic> body;
    try {
      final raw = await utf8.decoder.bind(request).join();
      body = jsonDecode(raw) as Map<String, dynamic>;
    } catch (e) {
      request.response
        ..statusCode = HttpStatus.badRequest
        ..write(jsonEncode({'error': 'invalid JSON: $e'}));
      await request.response.close();
      return;
    }

    await _serialized(() => _generate(request, body));
  }

  /// Runs one turn at a time. The next request waits for the previous native
  /// conversation to be closed, never for another request's network I/O.
  Future<T> _serialized<T>(Future<T> Function() action) {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return previous
        .catchError((_) {})
        .then((_) => action())
        .whenComplete(done.complete);
  }

  Future<void> _generate(HttpRequest request, Map<String, dynamic> body) async {
    final model = _model;
    if (model == null) {
      request.response
        ..statusCode = HttpStatus.serviceUnavailable
        ..write(jsonEncode({'error': 'local model is not loaded'}));
      await request.response.close();
      return;
    }

    final messages = _messages(body['messages']);
    final tools = _tools(body['tools']);
    final streaming = body['stream'] == true;
    final maxTokens = _int(body['max_tokens']);
    final temperature = _double(body['temperature']) ?? 0.7;
    final topP = _double(body['top_p']);
    final topK = _int(body['top_k']);
    final system = messages
        .where((m) => m.role == 'system')
        .map((m) => m.content)
        .where((s) => s.trim().isNotEmpty)
        .join('\n\n');

    final chat = await model.openChat(
      temperature: temperature,
      topK: topK ?? 40,
      topP: topP,
      // Explicit, and the same decision desktop makes with `--reasoning off`.
      isThinking: false,
      modelType: ModelType.gemma4,
      systemInstruction: system.isEmpty ? null : system,
      tools: tools,
      supportsFunctionCalls: tools.isNotEmpty,
      toolChoice: tools.isEmpty ? ToolChoice.none : ToolChoice.auto,
      maxOutputTokens: maxTokens,
    );

    try {
      // Replay prior turns as STRUCTURED messages. Staging every message via
      // addQueryChunk() concatenates them into one text buffer, which reaches
      // the Conversation API as a single role-less user message. The model
      // then sees the system prompt plus one flat blob, so a roleplay scene
      // repeats its opening line no matter what the user says next.
      final replayable = messages.where((m) => m.role != 'system').toList();
      final historyEnd = replayable.isEmpty ? 0 : replayable.length - 1;
      final history = <Map<String, Object?>>[
        for (final m in replayable.take(historyEnd))
          {
            'role': m.role == 'assistant' ? 'assistant' : 'user',
            'content': [
              {
                'type': 'text',
                'text': m.role == 'tool'
                    ? 'Tool result:\n${m.content}'
                    : m.content,
              },
            ],
          },
      ];
      seedChatHistory(chat, history);
      final latest = replayable.isEmpty ? null : replayable.last;
      if (latest != null && latest.content.trim().isNotEmpty) {
        // Only the NEW message goes through Dart's query buffer; earlier turns
        // are replayed by LiteRT with their real roles.
        await chat.addQueryChunk(
          Message.text(text: latest.content, isUser: true),
        );
      }
      AndroidRuntimeDiagnostics.log(
        'turn_context history=${history.length} '
        'roles=${history.map((m) => m['role']).join(',')} '
        'latest=${latest?.role ?? 'none'}',
      );

      if (streaming) {
        await _streamResponse(request, chat, body);
      } else {
        await _nonStreamingResponse(request, chat, body);
      }
    } catch (e, st) {
      DebugLog.log('LLM-ENGINE', 'Android LiteRT-LM turn failed: $e\n$st');
      try {
        request.response
          ..statusCode = HttpStatus.internalServerError
          ..write(jsonEncode({'error': '$e'}));
        await request.response.close();
      } catch (_) {
        // Headers may already be on the wire (streaming). The client sees the
        // closed stream as a transport error, which is the honest signal.
      }
    } finally {
      try {
        await chat.close();
      } catch (_) {}
    }
  }

  Future<void> _streamResponse(
    HttpRequest request,
    InferenceChat chat,
    Map<String, dynamic> body,
  ) async {
    final modelName = (body['model'] as String?) ?? 'gemma-4-e2b';
    final response = request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      )
      ..headers.set('Cache-Control', 'no-cache');

    final id = 'chatcmpl-${DateTime.now().microsecondsSinceEpoch}';
    final created = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final calls = <_ToolCall>[];
    var index = 0;
    final generationTimer = Stopwatch()..start();

    void emit(Map<String, dynamic> delta, {String? finish}) {
      response.write(
        'data: ${jsonEncode({
          'id': id,
          'object': 'chat.completion.chunk',
          'created': created,
          'model': modelName,
          'choices': [
            {'index': 0, 'delta': delta, 'finish_reason': finish},
          ],
        })}\n\n',
      );
    }

    await for (final part in chat.generateChatResponseAsync()) {
      switch (part) {
        case TextResponse(:final token):
          if (token.isNotEmpty) emit({'content': token});
        case FunctionCallResponse(:final name, :final args):
          calls.add(_ToolCall(index: index++, name: name, args: args));
        case ParallelFunctionCallResponse(calls: final parallel):
          for (final call in parallel) {
            calls.add(
              _ToolCall(index: index++, name: call.name, args: call.args),
            );
          }
        case ThinkingResponse():
          // Thinking is disabled. If a bundle emits it anyway, it is not part
          // of the assistant reply and must not reach speech or history.
          break;
      }
    }
    _logGenerationMetrics(chat, generationTimer, mode: 'stream');

    if (calls.isNotEmpty) {
      emit({
        'tool_calls': [
          for (final call in calls)
            {
              'index': call.index,
              'id': call.id,
              'type': 'function',
              'function': {
                'name': call.name,
                'arguments': jsonEncode(call.args),
              },
            },
        ],
      }, finish: 'tool_calls');
    } else {
      emit(const <String, dynamic>{}, finish: 'stop');
    }
    response.write('data: [DONE]\n\n');
    await response.close();
  }

  Future<void> _nonStreamingResponse(
    HttpRequest request,
    InferenceChat chat,
    Map<String, dynamic> body,
  ) async {
    final text = StringBuffer();
    final calls = <_ToolCall>[];
    var index = 0;
    final generationTimer = Stopwatch()..start();

    await for (final part in chat.generateChatResponseAsync()) {
      switch (part) {
        case TextResponse(:final token):
          text.write(token);
        case FunctionCallResponse(:final name, :final args):
          calls.add(_ToolCall(index: index++, name: name, args: args));
        case ParallelFunctionCallResponse(calls: final parallel):
          for (final call in parallel) {
            calls.add(
              _ToolCall(index: index++, name: call.name, args: call.args),
            );
          }
        case ThinkingResponse():
          break;
      }
    }
    _logGenerationMetrics(chat, generationTimer, mode: 'complete');

    final message = <String, dynamic>{
      'role': 'assistant',
      'content': text.toString(),
      if (calls.isNotEmpty)
        'tool_calls': [
          for (final call in calls)
            {
              'id': call.id,
              'type': 'function',
              'function': {
                'name': call.name,
                'arguments': jsonEncode(call.args),
              },
            },
        ],
    };

    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode({
          'id': 'chatcmpl-${DateTime.now().microsecondsSinceEpoch}',
          'object': 'chat.completion',
          'created': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'model': body['model'] ?? 'gemma-4-e2b',
          'choices': [
            {
              'index': 0,
              'message': message,
              'finish_reason': calls.isEmpty ? 'stop' : 'tool_calls',
            },
          ],
        }),
      );
    await request.response.close();
  }

  void _logGenerationMetrics(
    InferenceChat chat,
    Stopwatch timer, {
    required String mode,
  }) {
    timer.stop();
    try {
      // LiteRT-LM returns accurate benchmark token counts after generation.
      // No request or response text is included in this event.
      final metrics = chat.session.getSessionMetrics();
      AndroidRuntimeDiagnostics.log(
        'generation mode=$mode elapsed_ms=${timer.elapsedMilliseconds} '
        'input_tokens=${metrics.inputTokens} '
        'output_tokens=${metrics.outputTokens} '
        'ttft_ms=${metrics.timeToFirstTokenMs?.toStringAsFixed(1) ?? 'na'} '
        'tokens_per_second=${metrics.tokensPerSecond?.toStringAsFixed(2) ?? 'na'}',
      );
    } catch (e) {
      AndroidRuntimeDiagnostics.log(
        'generation mode=$mode elapsed_ms=${timer.elapsedMilliseconds} '
        'metrics=unavailable error=${e.runtimeType}',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Request mapping
  // ---------------------------------------------------------------------------

  List<_ChatMessage> _messages(Object? raw) {
    if (raw is! List) return const [];
    final out = <_ChatMessage>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final role = (item['role'] as String?) ?? 'user';
      out.add(_ChatMessage(role: role, content: _content(item['content'])));
    }
    return out;
  }

  /// OpenAI content may be a plain string or a list of typed parts. Android
  /// local chat is text-only, so image/audio parts contribute nothing.
  String _content(Object? raw) {
    if (raw is String) return raw;
    if (raw is List) {
      final parts = <String>[];
      for (final part in raw) {
        if (part is Map && part['type'] == 'text' && part['text'] is String) {
          parts.add(part['text'] as String);
        }
      }
      return parts.join('\n');
    }
    return '';
  }

  List<Tool> _tools(Object? raw) {
    if (raw is! List) return const [];
    final out = <Tool>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final fn = item['function'];
      if (fn is! Map) continue;
      final name = fn['name'];
      if (name is! String || name.isEmpty) continue;
      final params = fn['parameters'];
      out.add(
        Tool(
          name: name,
          description: (fn['description'] as String?) ?? '',
          parameters: params is Map<String, dynamic>
              ? params
              : (params is Map
                    ? params.map((k, v) => MapEntry('$k', v))
                    : const <String, dynamic>{}),
        ),
      );
    }
    return out;
  }

  int? _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value');

  double? _double(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value');
}

class _ChatMessage {
  const _ChatMessage({required this.role, required this.content});
  final String role;
  final String content;
}

class _ToolCall {
  _ToolCall({required this.index, required this.name, required this.args});
  final int index;
  final String name;
  final Map<String, dynamic> args;

  String get id => 'call_$index';
}
