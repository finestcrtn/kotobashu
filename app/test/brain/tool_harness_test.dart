import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/tool_harness.dart';

void main() {
  group('ToolHarness', () {
    test('starts at generation 0 and is not stale', () {
      final h = ToolHarness();
      expect(h.generation, 0);
      expect(h.isStale(0), isFalse);
    });

    test('cancelAll bumps the generation so every in-flight result is stale',
        () {
      final h = ToolHarness();
      final gen = h.generation;
      h.start(); // pretend a tool call is in flight
      h.cancelAll();
      expect(h.generation, isNot(gen));
      expect(h.isStale(gen), isTrue);
    });

    test('cancelAll aborts every live token and clears the registry', () {
      final h = ToolHarness();
      final a = h.start();
      final b = h.start();
      expect(h.liveCount, 2);
      h.cancelAll();
      expect(a.isCancelled, isTrue);
      expect(b.isCancelled, isTrue);
      expect(h.liveCount, 0);
    });

    test('done() releases a finished token; cancelAll stays idempotent', () {
      final h = ToolHarness();
      final t = h.start();
      h.done(t);
      expect(h.liveCount, 0);
      h.cancelAll();
      h.cancelAll();
      // A finished call must NOT be retro-cancelled.
      expect(t.isCancelled, isFalse);
    });

    test('a token started AFTER cancelAll is live and usable', () {
      final h = ToolHarness();
      h.cancelAll();
      final t = h.start();
      expect(t.isCancelled, isFalse);
      h.done(t);
    });

    test('result of a cancelled call is dropped, later one is kept', () async {
      final h = ToolHarness();
      // Call A starts, then the user sends a new message.
      final genA = h.generation;
      final tokenA = h.start();
      h.cancelAll();
      expect(tokenA.isCancelled, isTrue);
      expect(h.isStale(genA), isTrue, reason: 'A must not paint');

      // Call B starts after the boundary.
      final genB = h.generation;
      expect(h.isStale(genB), isFalse, reason: 'B is the current turn');
    });
  });

  group('CancelToken', () {
    test('is idempotent and observable', () {
      final t = CancelToken();
      expect(t.isCancelled, isFalse);
      t.cancel();
      expect(t.isCancelled, isTrue);
      t.cancel();
      expect(t.isCancelled, isTrue);
    });
  });

  group('cancelled call (real socket)', () {
    // A tiny local server: accepts the request, then stalls forever. Without an
    // abort the call would hang; with one it must fail fast with
    // LlmCancelledException and must NOT be retried.
    late HttpServer server;
    late int hits;

    setUp(() async {
      hits = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        hits++;
        await req.drain<void>();
        // Never respond: the client must give up because we cancelled.
      });
    });

    tearDown(() async => server.close(force: true));

    test('aborting mid-flight throws LlmCancelledException without retrying',
        () async {
      final client = LlmClient(
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'm',
        streaming: false,
      );
      final token = CancelToken();
      final future = client.chatCompletion(
        messages: [
          {'role': 'user', 'content': 'hi'}
        ],
        stream: false,
        cancelToken: token,
      );
      // Give the request a moment to reach the server, then kill it.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      token.cancel();
      await expectLater(future, throwsA(isA<LlmCancelledException>()));
      expect(hits, 1, reason: 'a cancelled call must never be retried');
      client.dispose();
    });

    test('cancelling before the call starts still aborts it', () async {
      final client = LlmClient(
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'm',
        streaming: false,
      );
      final token = CancelToken()..cancel();
      await expectLater(
        client.chatCompletion(
          messages: [
            {'role': 'user', 'content': 'hi'}
          ],
          stream: false,
          cancelToken: token,
        ),
        throwsA(isA<LlmCancelledException>()),
      );
      client.dispose();
    });
  });

  group('per-call sampling does not mutate the client', () {
    test('temperature override is per call', () async {
      final seen = <Map<String, dynamic>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        seen.add(jsonDecode(body) as Map<String, dynamic>);
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'choices': [
              {
                'message': {'content': 'ok'}
              }
            ]
          }));
        await req.response.close();
      });
      final client = LlmClient(
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'm',
        streaming: false,
        temperature: 0.4,
      );
      await client.chatCompletion(
        messages: [
          {'role': 'user', 'content': 'a'}
        ],
        stream: false,
        temperature: 0.2,
      );
      expect(seen.single['temperature'], 0.2);
      // The shared field is untouched — this is the race that used to exist.
      expect(client.temperature, 0.4);
      await client.chatCompletion(
        messages: [
          {'role': 'user', 'content': 'b'}
        ],
        stream: false,
      );
      expect(seen.last['temperature'], 0.4);
      client.dispose();
      await server.close(force: true);
    });
  });
}
