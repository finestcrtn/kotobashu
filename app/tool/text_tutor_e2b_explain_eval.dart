// E2B prompt evaluation for TextTutor Explain tool.
//
//   dart run tool/text_tutor_e2b_explain_eval.dart [--only 1,2]
// Report: /tmp/opencode/text-tutor-e2b-explain-eval.txt
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart' as main_prompts;
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _model =
    '/home/finestcrtn/.local/share/com.kotoba.kotoba/models/llm/gguf/google_gemma-4-E2B-it-Q4_K_M.gguf';
const _server =
    '/home/finestcrtn/.kotoba-proven-models/engines/llama-bin/llama-server';

const _chunks = [
  'あーもう本当になんて素晴らしき世界',
  'コソコソして隠したがったって',
  'お兄さんが私達を捨てた事を、非難はしませんし責める権利もありません。',
];

const _e1 = '''You are a concise {target} tutor. Explain the {target} text to an {native} speaker by breaking it into meaningful building blocks. Reply in {native} only.

Example:
IN: 今日はいい天気ですね。
OUT:
今日は - today; topic marked by は
いい天気 - good weather; いい modifies 天気
ですね - isn't it; polite です + ね seeking agreement

Rules:
- One line per block: {target} word or phrase - meaning; its grammar role here.
- Cover the important blocks in order. Group words that belong together.
- Explain particles, endings and forms simply.
- No intro, no summary, no closing line. Never write labels like PIECE.
- Write {target} only in its normal script. No romaji, no braces, no brackets.
Text: {msg}''';

const _e2 = '''You are a {target} tutor. Your student is reading {target}. Explain the {target} text below in {native}. Reply in {native} only.

Write it like this:
First give the meaning of the whole text in one short {native} sentence.
Then list the important parts, one per line:
{target} part - meaning; what its grammar does here.

Rules:
- Explain particles, verb endings and forms simply.
- Do not write labels like PIECE or copy these rules.
- No romaji. No braces or brackets around words.
Text: {msg}''';

const _e3 = '''You are a {target} tutor for an {native} speaker. Reply in {native} only.
Explain the {target} text by listing its important parts. One line per part:
{target} part - meaning; what the grammar does here.
Start directly with the first part. No intro or summary. Explain particles and verb forms simply. Write {target} only in its normal script, with no romaji, no braces and no brackets.
Text: {msg}''';

/// Main app's proven explain prompt (Japanese-specific baseline).
String _mainPrompt(String chunk) =>
    main_prompts.explainPrompt.replaceAll('{msg}', chunk);

Future<void> main(List<String> args) async {
  Set<int>? only;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--only' && i + 1 < args.length) {
      only = args[i + 1].split(',').map(int.parse).toSet();
    }
  }
  String fill(String t, String chunk) => t
      .replaceAll('{native}', 'English')
      .replaceAll('{target}', 'Japanese')
      .replaceAll('{msg}', chunk);
  final variants = <int, (String, String Function(String))>{
    1: ('E1 main-like with example', (c) => fill(_e1, c)),
    2: ('E2 meaning first + parts', (c) => fill(_e2, c)),
    3: ('E3 minimal parts only', (c) => fill(_e3, c)),
    4: ('E4 MAIN APP explain prompt', _mainPrompt),
  };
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
    for (final entry in variants.entries) {
      if (only != null && !only.contains(entry.key)) continue;
      final (label, build) = entry.value;
      out.writeln('########## $label ##########');
      for (final chunk in _chunks) {
        final sys = build(chunk);
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': sys},
            {'role': 'user', 'content': chunk},
          ],
          stream: false,
          temperature: 0.2,
          maxTokens: 450,
        );
        out.writeln('--- CHUNK: $chunk  (sys=${sys.length}c)');
        out.writeln(raw.trim());
        out.writeln('');
      }
    }
  } catch (e, st) {
    out.writeln('Eval failed: $e\n$st');
  } finally {
    service.stop();
  }
  const path = '/tmp/opencode/text-tutor-e2b-explain-eval.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
