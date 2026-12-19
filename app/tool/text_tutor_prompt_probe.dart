// Live check of the TextTutor prompts against a real local model.
//
//   dart run tool/text_tutor_prompt_probe.dart [--model /path/to.gguf]
//
// Verifies:
//  1. Explain output for Japanese has NO romaji / parenthetical readings.
//  2. The tutor answers a usage question directly instead of re-explaining.
// Report: /tmp/opencode/text-tutor-prompt-probe.txt
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_prompts.dart';

const _defaultModel =
    '/home/finestcrtn/.kotoba-proven-models/adopted-models/google_gemma-4-E2B-it-Q4_K_M.gguf';
const _server =
    '/home/finestcrtn/.kotoba-proven-models/engines/llama-bin/llama-server';

const _chunks = ['「私らしさ」って武器へと変えて切り開いていけ', '上等さ 取るに足んない', '同情じゃ救えないから'];

/// Heuristic for leaked romaji: Latin letters inside parentheses/brackets, or a
/// Latin-letter word directly after a Japanese chunk on the same line.
final _romajiInBrackets = RegExp(
  r'''[\(\[（［]\s*[A-Za-z][A-Za-z\s\-'.,]{1,}[\)\]）］]''',
);
final _knownRomaji = RegExp(
  r'\b(yukkuri|onegaishimasu|arigatou|konnichiwa|kanji|kana|watashi|kore|sore|daijoubu|sugoi|kawaii|yabai|maji|hontou|tabemasu|ikimasu|desu|masu|dōjō|doujou|jōtō|joutou|wa|ga|o|ni|de|kara|made|no)\b',
  caseSensitive: false,
);
final _macronRomaji = RegExp(r'[A-Za-z]*[āīūēōĀĪŪĒŌ][A-Za-z]*');

String? findRomaji(String text) {
  final b = _romajiInBrackets.firstMatch(text);
  if (b != null) return 'bracketed Latin text: ${b.group(0)}';
  final m = _macronRomaji.firstMatch(text);
  if (m != null) return 'macron romaji: ${m.group(0)}';
  final k = _knownRomaji.firstMatch(text);
  if (k != null) return 'romaji word: ${k.group(0)}';
  return null;
}

Future<void> main(List<String> args) async {
  var model = _defaultModel;
  for (var i = 0; i < args.length - 1; i++) {
    if (args[i] == '--model') model = args[i + 1];
  }
  final out = StringBuffer();
  final service = LocalLlmService();
  try {
    final url = await service.start(
      modelPath: model,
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

    out.writeln('===== EXPLAIN (Japanese, no-romaji rules injected) =====');
    for (final chunk in _chunks) {
      final filled = explainSys.replaceAll('{msg}', chunk);
      final raw = await client.chatCompletion(
        messages: [
          {'role': 'system', 'content': filled},
          {'role': 'user', 'content': chunk},
        ],
        stream: false,
        temperature: 0.2,
        maxTokens: 512,
      );
      final cleaned = stripJapaneseRomajiAnnotations(raw.trim());
      final leak = findRomaji(cleaned);
      out.writeln('CHUNK: $chunk');
      out.writeln(cleaned);
      out.writeln('ROMAJI-LINT: ${leak ?? 'clean'}');
      out.writeln('');
    }

    out.writeln('===== TUTOR: usage question =====');
    for (final chunk in _chunks) {
      final initial = fillTextTutorPrompt(
        textTutorInitialMessage,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
        targetCode: 'ja',
        chunk: chunk,
        msg: 'How can I use this phrase in real life?',
      );
      final raw = await client.chatCompletion(
        messages: [
          {'role': 'system', 'content': tutorSys},
          {'role': 'user', 'content': initial},
        ],
        stream: false,
        temperature: 0.4,
        maxTokens: 512,
      );
      final cleaned = stripJapaneseRomajiAnnotations(raw.trim());
      final leak = findRomaji(cleaned);
      out.writeln('CHUNK: $chunk');
      out.writeln('Q: How can I use this phrase in real life?');
      out.writeln(cleaned);
      out.writeln('ROMAJI-LINT: ${leak ?? 'clean'}');
      out.writeln('');
    }
  } catch (e, st) {
    out.writeln('Probe failed: $e\n$st');
  } finally {
    service.stop();
  }
  final path = '/tmp/opencode/text-tutor-prompt-probe.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
