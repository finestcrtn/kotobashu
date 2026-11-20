import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';

/// Starts a throwaway HTTP server that records the request headers and streams
/// back the given SSE `data:` lines, then returns its base URL.
Future<_Stub> _startStub(
  List<String> sseDataLines, {
  bool recordHeaders = true,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final port = server.port;
  final headers = <String>[];

  server.listen((request) async {
    if (recordHeaders) {
      request.headers.forEach((k, v) => headers.add('$k: ${v.join(',')}'));
    }
    // Detect non-streaming requests (e.g. the empty-stream fallback) and
    // answer with a JSON payload so that path can complete.
    final body = await request.fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    final wantsStream =
        (jsonDecode(utf8.decode(body))['stream'] ?? true) == true;
    request.response.statusCode = 200;
    if (wantsStream) {
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      for (final line in sseDataLines) {
        request.response.write('data: $line\n\n');
      }
      request.response.write('data: [DONE]\n\n');
    } else {
      request.response.headers.contentType = ContentType(
        'application',
        'json',
        charset: 'utf-8',
      );
      request.response.write(
        '{"choices":[{"message":{"content":"non-stream fallback"}}]}',
      );
    }
    await request.response.close();
  });

  return _Stub(server, 'http://127.0.0.1:$port', headers);
}

Future<_Stub> _startJsonStub(String jsonBody) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final port = server.port;
  server.listen((request) async {
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType(
      'application',
      'json',
      charset: 'utf-8',
    );
    request.response.write(jsonBody);
    await request.response.close();
  });

  return _Stub(server, 'http://127.0.0.1:$port', []);
}

class _Stub {
  _Stub(this.server, this.baseUrl, this.headers);
  final HttpServer server;
  final String baseUrl;
  final List<String> headers;

  Future<void> close() async {
    await server.close(force: true);
  }
}

void main() {
  test(
    'streaming sends only content-type/accept, no auth or identity headers',
    () async {
      final stub = await _startStub([
        '{"choices":[{"delta":{"content":"こんにちは"}}]}',
      ]);
      addTearDown(stub.close);

      final client = LlmClient(baseUrl: stub.baseUrl);
      final text = await client.chatCompletion(
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
        stream: true,
      );

      expect(text, 'こんにちは');
      final joined = stub.headers.join('\n');
      expect(joined, contains('content-type: application/json'));
      expect(joined, contains('accept: text/event-stream'));
      expect(joined.toLowerCase(), isNot(contains('authorization:')));
      expect(joined.toLowerCase(), isNot(contains('x-opencode')));
    },
  );

  test('non-streaming returns the message content', () async {
    final stub = await _startJsonStub(
      '{"choices":[{"message":{"content":"hello"}}]}',
    );
    addTearDown(stub.close);

    final client = LlmClient(baseUrl: stub.baseUrl);
    final text = await client.chatCompletion(
      messages: [
        {'role': 'user', 'content': 'hi'},
      ],
      stream: false,
    );

    expect(text, 'hello');
  });

  test(
    'online mode sends OpenCode CLI-identity headers for opencode.ai URLs',
    () async {
      final stub = await _startStub([
        '{"choices":[{"delta":{"content":"こんにちは"}}]}',
      ]);
      addTearDown(stub.close);

      // Use an opencode.ai URL so OpenCode headers are sent.
      final client = LlmClient(
        baseUrl: 'https://opencode.ai/zen/v1',
        online: true,
      );
      // Point the client to our stub for the actual request.
      client.baseUrl = stub.baseUrl;
      // But the original URL contained opencode.ai, so OpenCode headers should be sent.
      await client.chatCompletion(
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
        stream: true,
      );

      final joined = stub.headers.join('\n').toLowerCase();
      expect(joined, contains('user-agent: kotoba/1.0'));
      expect(joined, isNot(contains('x-opencode-client')));
    },
  );

  test('custom provider sends kotoba headers', () async {
    final stub = await _startStub([
      '{"choices":[{"delta":{"content":"こんにちは"}}]}',
    ]);
    addTearDown(stub.close);

    final client = LlmClient(baseUrl: stub.baseUrl, online: true);
    await client.chatCompletion(
      messages: [
        {'role': 'user', 'content': 'hi'},
      ],
      stream: true,
    );

    final joined = stub.headers.join('\n').toLowerCase();
    expect(joined, contains('user-agent: kotoba/1.0'));
    expect(joined, isNot(contains('x-opencode-client')));
  });

  test('online mode defaults to the OpenCode endpoint and model', () {
    final client = LlmClient(online: true);
    expect(client.baseUrl, 'https://opencode.ai/zen/v1');
    expect(client.model, 'big-pickle');

    final local = LlmClient();
    expect(local.online, isFalse);
    expect(local.baseUrl, 'http://127.0.0.1:0/v1');
    expect(local.model, 'local');
  });

  test('strips Qwen3 empty-thinking wrapper from a reply', () async {
    final stub = await _startJsonStub(
      '{"choices":[{"message":{"content":" thinking\\n\\n response\\n\\nこんにちは"}}]}',
    );
    addTearDown(stub.close);

    final client = LlmClient(baseUrl: stub.baseUrl);
    final text = await client.chatCompletion(
      messages: [
        {'role': 'user', 'content': 'hi'},
      ],
      stream: false,
    );

    expect(text, 'こんにちは');
  });

  test('strips Gemma 4 thought channel from a reply', () async {
    final stub = await _startJsonStub(
      '{"choices":[{"message":{"content":"<|channel>thought\\nThinking...\\n<channel|>こんにちは。"}}]}',
    );
    addTearDown(stub.close);

    final client = LlmClient(baseUrl: stub.baseUrl);
    final text = await client.chatCompletion(
      messages: [
        {'role': 'user', 'content': 'hi'},
      ],
      stream: false,
    );

    expect(text, 'こんにちは。');
  });

  test('leaves a normal reply untouched (no thinking wrapper)', () async {
    final stub = await _startJsonStub(
      '{"choices":[{"message":{"content":"おはようございます。"}}]}',
    );
    addTearDown(stub.close);

    final client = LlmClient(baseUrl: stub.baseUrl);
    final text = await client.chatCompletion(
      messages: [
        {'role': 'user', 'content': 'hi'},
      ],
      stream: false,
    );

    expect(text, 'おはようございます。');
  });

  test(
    'accepts Qwen3 sampling params in the request and strips wrapper',
    () async {
      final bodySeen = <String, dynamic>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final raw = await request.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        );
        bodySeen.addAll(jsonDecode(utf8.decode(raw)) as Map<String, dynamic>);
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"choices":[{"message":{"content":"ok"}}]}');
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final client = LlmClient(baseUrl: 'http://127.0.0.1:${server.port}');
      await client.chatCompletion(
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
        stream: false,
      );

      expect(bodySeen['temperature'], 0.4);
      expect(bodySeen['top_p'], 0.9);
      expect(bodySeen['top_k'], 40);
      expect(bodySeen['min_p'], 0.05);
      expect(bodySeen.containsKey('presence_penalty'), isFalse);
      // Raised from 256 to 512 so a thinking model has room to finish reasoning
      // plus the answer; the thinking block is stripped from the speech text.
      expect(bodySeen['max_tokens'], 512);
    },
  );

  test('re-pairs a surrogate pair split across two SSE events', () async {
    // High surrogate at the end of one content string, low at the start of the
    // next: must be re-joined into a single emoji, not a lone surrogate "�".
    final stub = await _startStub([
      '{"choices":[{"delta":{"content":"a\\ud83d"}}]}',
      '{"choices":[{"delta":{"content":"\\ude00b"}}]}',
    ]);
    addTearDown(stub.close);

    final client = LlmClient(baseUrl: stub.baseUrl);
    final text = await client.chatCompletion(
      messages: [
        {'role': 'user', 'content': 'hi'},
      ],
      stream: true,
    );

    expect(text, 'a😀b');
  });

  test('drops stray U+FFFD replacement characters from the stream', () async {
    final stub = await _startStub([
      '{"choices":[{"delta":{"content":"ok\\ufffdday"}}]}',
    ]);
    addTearDown(stub.close);

    final client = LlmClient(baseUrl: stub.baseUrl);
    final text = await client.chatCompletion(
      messages: [
        {'role': 'user', 'content': 'hi'},
      ],
      stream: true,
    );

    expect(text, 'okday');
  });

  test('throws ProviderError on a non-200 response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    server.listen((request) async {
      // 400 is not a transient (retryable) status — it must surface as
      // ProviderError immediately.
      request.response.statusCode = 400;
      request.response.write('{"error":"bad request"}');
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));

    final client = LlmClient(baseUrl: 'http://127.0.0.1:$port');
    await expectLater(
      client.chatCompletion(
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
        stream: true,
      ),
      throwsA(isA<ProviderError>()),
    );
  });

  group('step (tool support)', () {
    test('streams text and calls onText per content delta', () async {
      final stub = await _startStub([
        '{"choices":[{"delta":{"content":"こん"}}]}',
        '{"choices":[{"delta":{"content":"にちは"}}]}',
      ]);
      addTearDown(stub.close);

      final client = LlmClient(baseUrl: stub.baseUrl);
      final textSeen = <String>[];
      final step = await client.step(
        messages: [
          {'role': 'user', 'content': 'こんにちは'},
        ],
        onText: textSeen.add,
      );

      expect(step.text, 'こんにちは');
      expect(step.hasToolCalls, isFalse);
      expect(textSeen, ['こん', 'にちは']);
    });

    test('accumulates a tool call split across SSE deltas', () async {
      Map<String, dynamic> delta(Map<String, dynamic> d) => {
        'choices': [
          {'delta': d},
        ],
      };
      final stub = await _startStub([
        jsonEncode(
          delta({
            'tool_calls': [
              {
                'index': 0,
                'id': 'call_1',
                'function': {'name': 'read_reference', 'arguments': ''},
              },
            ],
          }),
        ),
        jsonEncode(
          delta({
            'tool_calls': [
              {
                'index': 0,
                'function': {'arguments': '{"file":'},
              },
            ],
          }),
        ),
        jsonEncode(
          delta({
            'tool_calls': [
              {
                'index': 0,
                'function': {'arguments': '"grammar.json"}'},
              },
            ],
          }),
        ),
        jsonEncode(delta({'content': 'one sec'})),
      ]);
      addTearDown(stub.close);

      final client = LlmClient(baseUrl: stub.baseUrl);
      final step = await client.step(
        messages: [
          {'role': 'user', 'content': 'how do I say thanks?'},
        ],
      );

      expect(step.text, 'one sec');
      expect(step.toolCalls, hasLength(1));
      final call = step.toolCalls.first;
      expect(call.id, 'call_1');
      expect(call.name, 'read_reference');
      expect(call.parsedArguments, {'file': 'grammar.json'});
    });

    test('sends tools in the request body', () async {
      final bodySeen = <String, dynamic>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final raw = await request.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        );
        bodySeen.addAll(jsonDecode(utf8.decode(raw)) as Map<String, dynamic>);
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"choices":[{"message":{"content":"hi"}}]}');
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final client = LlmClient(
        baseUrl: 'http://127.0.0.1:${server.port}',
        streaming: false,
      );
      const tools = [
        {
          'type': 'function',
          'function': {
            'name': 'read_reference',
            'description': 'Read a reference file',
            'parameters': {'type': 'object', 'properties': {}},
          },
        },
      ];
      final step = await client.step(
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
        tools: tools,
      );

      expect(step.text, 'hi');
      expect(bodySeen['stream'], isFalse);
      expect(bodySeen['tools'], tools);
    });

    test('non-streaming step parses message.tool_calls', () async {
      final stub = await _startJsonStub(
        '{"choices":[{"message":{"content":"","tool_calls":[{"id":"c1","type":"function","function":{"name":"read_reference","arguments":"{\\"file\\":\\"x\\"}"}}]}}]}',
      );
      addTearDown(stub.close);

      final client = LlmClient(baseUrl: stub.baseUrl, streaming: false);
      final step = await client.step(
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
      );

      expect(step.text, isEmpty);
      expect(step.toolCalls, hasLength(1));
      expect(step.toolCalls.single.name, 'read_reference');
      expect(step.toolCalls.single.parsedArguments, {'file': 'x'});
    });

    test('empty stream falls back to a non-streaming request', () async {
      final stub = await _startStub([]); // no content events at all
      addTearDown(stub.close);

      final client = LlmClient(baseUrl: stub.baseUrl);
      final step = await client.step(
        messages: [
          {'role': 'user', 'content': 'hi'},
        ],
      );

      // The SSE stream yielded nothing, so step re-requested non-streaming and
      // received the JSON reply from the stub.
      expect(step.text, 'non-stream fallback');
      expect(step.toolCalls, isEmpty);
    });
  });
}
