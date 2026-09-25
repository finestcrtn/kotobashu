import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _modelPath =
    '/home/finestcrtn/.local/share/kotoba-models/LFM2.5-2.6B-QAD-Q4_0.gguf';
const _serverBinary =
    '/home/finestcrtn/.local/share/kotoba-llama/llama.cpp/build/bin/llama-server';

void main() {
  test(
    'local Gemma server serves a cleaned bare reply through LlmClient',
    skip: 'Requires running llama-server with GPU — run manually',
    () async {
      if (!File(_modelPath).existsSync()) {
        markTestSkipped('No local model at $_modelPath');
        return;
      }
      if (!File(_serverBinary).existsSync()) {
        markTestSkipped('No llama-server at $_serverBinary');
        return;
      }
      final service = LocalLlmService();
      try {
        final baseUrl = await service.start(
          modelPath: _modelPath,
          serverBinary: _serverBinary,
          gpuLayers: 99,
        );

        final client = LlmClient(baseUrl: baseUrl, model: 'local');
        final reply = await client.chatCompletion(
          messages: [
            {
              'role': 'user',
              'content': '日本語で話しましょう。簡単に挨拶してください。',
            },
          ],
          stream: false,
        );

        expect(reply.trim().isNotEmpty, isTrue);
        expect(reply.contains('<channel|>'), isFalse,
            reason: 'Gemma thought block should be stripped');
        // ignore: avoid_print
        print('=== CLEAN BARE REPLY ===\n$reply');
      } finally {
        // Always kill the server, even if an assertion above fails — otherwise
        // this test orphans a llama-server holding the model in RAM.
        await service.stop();
      }
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
