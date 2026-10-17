import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/warmup.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

/// Gated live probe (KOTOBA_LIVE=1): boots llama-server with the SAME flags the
/// app uses (incl. --flash-attn on + -t), warms up, and reports turn timings.
void main() {
  test('local boot + warmup + turns timing', () async {
    if (Platform.environment['KOTOBA_LIVE'] != '1') {
      markTestSkipped('KOTOBA_LIVE != 1');
      return;
    }
    const devModel =
        '/home/finestcrtn/.local/share/kotoba-models/LFM2.5-2.6B-QAD-Q4_0.gguf';
    if (!File(devModel).existsSync()) {
      markTestSkipped('dev model missing');
      return;
    }

    final svc = LocalLlmService();
    String baseUrl;
    try {
      baseUrl = await svc.start(
        modelPath: devModel,
        contextSize: 16384,
        threads: Platform.numberOfProcessors > 4
            ? Platform.numberOfProcessors - 2
            : Platform.numberOfProcessors,
      );
    } catch (e) {
      markTestSkipped('llama-server failed to start: $e');
      return;
    }
    try {
      final client = LlmClient(
        online: false,
        baseUrl: baseUrl,
        model: 'local',
        streaming: true,
      );
      const system =
          'You are Kotobashu, a language partner. Reply in Japanese. '
          'Keep it short and natural.';
      var sw = Stopwatch()..start();
      final warmed = await warmupBrain(client, system);
      sw.stop();
      // ignore: avoid_print
      print('WARMUP: ${sw.elapsedMilliseconds}ms warmed=$warmed');

      Future<int> turn(String line) async {
        final s = Stopwatch()..start();
        await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': system},
            {'role': 'user', 'content': line},
          ],
          stream: false,
        );
        s.stop();
        return s.elapsedMilliseconds;
      }

      final first = await turn('こんにちは。今日の天気はどうですか？');
      final second = await turn('いいですね。散歩に行きましょうか？');
      // ignore: avoid_print
      print('TURN-1: ${first}ms   TURN-2: ${second}ms');
      expect(first, greaterThan(0));
      expect(second, greaterThan(0));
    } finally {
      await svc.stop();
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}