// E2B prompt evaluation for TextTutor tutor chat.
//
//   dart run tool/text_tutor_e2b_chat_eval.dart [--only 1,2]
// Report: /tmp/opencode/text-tutor-e2b-chat-eval.txt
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

const _c1 = '''You are an English-speaking {target} tutor. The learner is reading {target} text and asks about one chunk. You MUST answer in {native}. Use {target} only for {target} words and example sentences. Never write your explanation in {target}.
Answer the learner's question directly and briefly. Do not explain the whole chunk unless asked.
If the learner asks how to use a word or phrase in real conversation, give 2-3 short natural {target} example sentences. Put each example on its own line, then its {native} meaning on the next line.
No romaji. No braces or brackets.''';

const _c2 = '''You are an English-speaking {target} tutor. The learner is reading {target} text and asks about one chunk. You MUST answer in {native}. Never reply in {target}; use {target} only for {target} words and example sentences.
Answer the learner's question directly and briefly.

Example:
Learner: How can I use 〜てしまう in real conversation?
Tutor: 〜てしまう means something happens completely or unexpectedly.
宿題を忘れてしまった。
I forgot my homework.
先に食べてしまってください。
Please go ahead and eat first.

If the learner asks how to use a word or phrase in real conversation, give 2-3 short natural {target} example sentences. Put each example on its own line, then its {native} meaning on the next line.
Do not explain the whole chunk unless asked. No romaji. No braces or brackets.''';

const _c3 = '''You are a {target} tutor. Answer in {native} only. Never reply in {target}; use {target} only inside example sentences.
The learner asks about a {target} chunk. Answer their question directly and briefly. If they ask for examples, give 2-3 {target} sentences, each followed by its {native} meaning on the next line. No romaji. No braces or brackets.''';

Future<void> main(List<String> args) async {
  Set<int>? only;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--only' && i + 1 < args.length) {
      only = args[i + 1].split(',').map(int.parse).toSet();
    }
  }
  String fill(String t, String chunk, String q) => t
      .replaceAll('{native}', 'English')
      .replaceAll('{target}', 'Japanese');
  String initial(String chunk, String q, {required bool englishReminder}) {
    final base = 'Text to study (Japanese):\n$chunk\n\nMy question: $q';
    return englishReminder ? '$base\n\nAnswer in English.' : base;
  }

  final variants = <int, (String, String Function(String, String), bool)>{
    1: ('C1 clear English-only + examples format', (c, q) => fill(_c1, c, q), false),
    2: ('C2 with worked example', (c, q) => fill(_c2, c, q), false),
    3: ('C3 minimal', (c, q) => fill(_c3, c, q), false),
    4: ('C4 C1 + Answer in English in user msg', (c, q) => fill(_c1, c, q), true),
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
      final (label, build,englishReminder) = entry.value;
      out.writeln('########## $label ##########');
      for (final (chunk, q) in _cases) {
        final sys = build(chunk, q);
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': sys},
            {
              'role': 'user',
              'content': initial(chunk, q, englishReminder: englishReminder),
            },
          ],
          stream: false,
          temperature: 0.4,
          maxTokens: 450,
        );
        out.writeln('--- CHUNK: $chunk  (sys=${sys.length}c)');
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
  const path = '/tmp/opencode/text-tutor-e2b-chat-eval.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
