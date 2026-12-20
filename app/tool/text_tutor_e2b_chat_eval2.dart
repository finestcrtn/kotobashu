// E2B chat eval round 2: force English explanations robustly.
//
//   dart run tool/text_tutor_e2b_chat_eval2.dart
// Report: /tmp/opencode/text-tutor-e2b-chat-eval2.txt
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _model =
    '/home/finestcrtn/.local/share/com.kotoba.kotoba/models/llm/gguf/google_gemma-4-E2B-it-Q4_K_M.gguf';
const _server =
    '/home/finestcrtn/.kotoba-proven-models/engines/llama-bin/llama-server';

const _cases = <(String chunk, String question)>[
  (
    'あーもう本当になんて素晴らしき世界',
    'How can I use なんて in Japanese real conversation? Give me examples.',
  ),
  (
    'コソコソして隠したがったって',
    'Explain the grammar of 隠したがったって in English.',
  ),
  (
    '同情じゃ救えないから',
    'How can I use this phrase in real life?',
  ),
];

const _c5 = '''You are a {target} tutor. You MUST write your answer in {native}. Never write explanation sentences in {target}. Use {target} ONLY for example sentences and quoted words.
Start your answer with an {native} explanation. Answer the learner's question directly and briefly. If they ask for examples, give 2-3 short natural {target} sentences: put each example on its own line, then its {native} meaning on the next line.
No romaji. No braces or brackets. Do not copy these rules.''';

const _c6 = '''You are a {target} tutor for an {native} speaker. The learner is reading a {target} text and asks about one chunk.
HARD RULES:
- Write EVERY explanation sentence in {native}. NEVER explain in {target}.
- {target} is allowed ONLY for quoted words and example sentences.
- Start your reply with an {native} sentence.
- Answer the question directly and briefly. Do not explain the whole chunk unless asked.
- If asked for examples, give 2-3 short natural {target} sentences: each sentence on its own line, then its {native} meaning on the next line.
- No romaji, no braces, no brackets.
WRONG: writing the explanation in {target}.
RIGHT: writing the explanation in {native}, using {target} only in examples.''';

const _c7 = '''You are a {target} tutor. Answer in {native} only. Never write full sentences in {target}; use {target} only for example sentences and quoted words.
Always use this format:
Explanation: (one or two short {native} sentences answering the question)
Examples:
{target} sentence
{native} meaning
{target} sentence
{native} meaning
Only add the Examples part when the learner asks for examples. No romaji. No braces or brackets. Do not copy these rules.''';

Future<void> main() async {
  String fill(String t) => t
      .replaceAll('{native}', 'English')
      .replaceAll('{target}', 'Japanese');
  String initial(String chunk, String q, {required bool reminder}) {
    final base = 'Text to study (Japanese):\n$chunk\n\nMy question: $q';
    return reminder ? '$base\n\nAnswer in English.' : base;
  }

  final variants = <int, (String, String Function(), bool, double)>{
    5: ('C5 start English + quoted only', () => fill(_c5), false, 0.4),
    6: ('C6 hard rules WRONG/RIGHT', () => fill(_c6), false, 0.4),
    7: ('C7 labeled Explanation/Examples', () => fill(_c7), false, 0.4),
    8: ('C5 + reminder, temp 0.2', () => fill(_c5), true, 0.2),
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
      final (label, build, reminder, temp) = entry.value;
      out.writeln('########## $label ##########');
      for (final (chunk, q) in _cases) {
        final sys = build();
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': sys},
            {
              'role': 'user',
              'content': initial(chunk, q, reminder: reminder),
            },
          ],
          stream: false,
          temperature: temp,
          maxTokens: 450,
        );
        out.writeln('--- CHUNK: $chunk  (sys=${sys.length}c temp=$temp)');
        out.writeln('Q: $q');
        out.writeln(raw.trim());
        out.writeln('');
      }
    }
  } catch (e, st) {
    out.writeln('Eval failed: $e\n$st');
  } finally {
    service.stop();
  }
  const path = '/tmp/opencode/text-tutor-e2b-chat-eval2.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
