// Final E2B verification of the app's actual TextTutor prompts.
//
//   dart run tool/text_tutor_e2b_final_check.dart
// Report: /tmp/opencode/text-tutor-e2b-final-check.txt
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_prompts.dart';

const _model =
    '/home/finestcrtn/.local/share/com.kotoba.kotoba/models/llm/gguf/google_gemma-4-E2B-it-Q4_K_M.gguf';
const _server =
    '/home/finestcrtn/.kotoba-proven-models/engines/llama-bin/llama-server';

const _chunks = [
  'あーもう本当になんて素晴らしき世界',
  'コソコソして隠したがったって',
  '同情じゃ救えないから',
];

const _questions = [
  'How can I use なんて in Japanese real conversation? Give me examples.',
  'Explain the grammar of 隠したがったって in English.',
  'How can I use this phrase in real life?',
];

Future<void> main() async {
  final out = StringBuffer();
  final service = LocalLlmService();
  try {
    final url = await service.start(
      modelPath: _model,
      serverBinary: _server,
      gpuLayers: 0,
      contextSize: 4096,
      threads: 8,
    );
    final client = LlmClient(baseUrl: url, streaming: false);
    final explainSys = fillTextTutorPrompt(
      textTutorExplainPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
    );
    final tutorSys = fillTextTutorPrompt(
      textTutorPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
    );

    out.writeln('===== EXPLAIN =====');
    for (final chunk in _chunks) {
      final raw = await client.chatCompletion(
        messages: [
          {'role': 'system', 'content': explainSys.replaceAll('{msg}', chunk)},
          {'role': 'user', 'content': chunk},
        ],
        stream: false,
        temperature: 0.2,
        maxTokens: 600,
      );
      out.writeln('--- CHUNK: $chunk');
      out.writeln(cleanTextTutorOutput(raw.trim(), japanese: true));
      out.writeln('');
    }

    out.writeln('===== CHAT =====');
    for (var i = 0; i < _chunks.length; i++) {
      final initial = fillTextTutorPrompt(
        textTutorInitialMessage,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
        chunk: _chunks[i],
        msg: _questions[i],
      );
      final raw = await client.chatCompletion(
        messages: [
          {'role': 'system', 'content': tutorSys},
          {'role': 'user', 'content': initial},
        ],
        stream: false,
        temperature: 0.4,
        maxTokens: 600,
      );
      out.writeln('--- CHUNK: ${_chunks[i]}');
      out.writeln('Q: ${_questions[i]}');
      out.writeln(cleanTextTutorOutput(raw.trim(), japanese: true));
      out.writeln('');
    }
  } catch (e, st) {
    out.writeln('Check failed: $e\n$st');
  } finally {
    service.stop();
  }
  const path = '/tmp/opencode/text-tutor-e2b-final-check.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
