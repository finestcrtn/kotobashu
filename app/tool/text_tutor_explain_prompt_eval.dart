// Manual evaluation of candidate TextTutor explain prompts on a real model.
//
//   dart run tool/text_tutor_explain_prompt_eval.dart [--model /path/to.gguf]
//
// Report: /tmp/opencode/text-tutor-explain-prompt-eval.txt
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_prompts.dart';

const _defaultModel =
    '/home/finestcrtn/.kotoba-proven-models/adopted-models/google_gemma-4-E2B-it-Q4_K_M.gguf';
const _server =
    '/home/finestcrtn/.kotoba-proven-models/engines/llama-bin/llama-server';

const _chunks = [
  '「お兄さんが私達を捨てた事を、非難はしませんし責める権利もありません。以前はお兄さんを咎めたりしてごめんなさいね。',
  '迷わずに突き進め step & step',
  '同情じゃ救えないから',
];

/// Variant A: main-app-style brick breakdown, no intro or closing line.
const _variantA = '''You are a concise {target} tutor. Explain the {target} text to a learner who speaks {native} by breaking it into meaningful building blocks. Reply in {native} only.

For each building block write one line:
{target block} - short meaning; its role or grammar here.
- Cover the blocks in the order they appear. Group words that belong together; a standalone word gets its own line.
- In the role note mention particles, endings, tense/politeness or forms when they matter.
- Do not write an introduction, a summary, or a closing line. Start directly with the first block.
- Quote only the {target} block in {target}; explain in {native}.
- Keep each note short (under ~14 words).
{script_rules}

Text: {msg}''';

/// Variant B: natural teacher prose, explicitly no fixed template/opener.
const _variantB = '''You are a {target} tutor helping a learner understand one piece of {target} text. Reply in {native} only.

Explain the text the way a teacher talks a student through it, in your own natural words. Do not use a template or a fixed opening phrase; start directly with whatever helps the learner most.
- Say what the line means and how its parts fit together.
- Highlight the grammar and word choices that matter for understanding it.
- Quote short {target} fragments.
- Be clear and compact; stop when the line is explained.
{script_rules}

Text: {msg}''';

/// Variant C: hybrid — natural prose explanation plus optional key pieces.
const _variantC = '''You are a {target} tutor. Reply in {native} only.

Explain this {target} text clearly in natural prose. Never start with a fixed phrase such as "The overall meaning is" and do not use a rigid template. Then, only where it helps, list the key pieces briefly as:
{target piece} - what it means and does here.
Skip trivial pieces. Keep the whole answer compact and stop when the line is fully explained.
{script_rules}

Text: {msg}''';

/// Variant D: refined C — direct meaning, no preamble, plain pieces.
const _variantD = '''You are a {target} tutor. Reply in {native} only.

Explain this {target} text in natural {native} prose so the learner understands the whole line. Start by giving its meaning in {native} directly — never with a preamble like "The overall meaning is", "This sentence means" or "This phrase is". Then, only if useful, list the key {target} pieces on separate lines in this shape:
{target piece} - what it means and does here.
Write the piece as plain {target} text (kana/kanji only) with no braces, brackets or quotes. Skip trivial pieces. Keep the answer compact: roughly 2-6 short lines, and stop once the line is clear.
{script_rules}

Text: {msg}''';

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
    final onlyD = args.contains('--only-d');
    final variants = <String, String>{
      if (!onlyD) 'A — brick breakdown (main-app style)': _variantA,
      if (!onlyD) 'B — natural teacher prose': _variantB,
      if (!onlyD) 'C — natural prose + key pieces': _variantC,
      'D — refined C (direct meaning, no preamble)': _variantD,
    };
    for (final entry in variants.entries) {
      out.writeln('########## ${entry.key} ##########');
      final sys = fillTextTutorPrompt(
        entry.value,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
        targetCode: 'ja',
      );
      for (final chunk in _chunks) {
        final filled = sys.replaceAll('{msg}', chunk);
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': filled},
            {'role': 'user', 'content': chunk},
          ],
          stream: false,
          temperature: 0.2,
          maxTokens: 700,
        );
        final cleaned = stripJapaneseRomajiAnnotations(raw.trim());
        out.writeln('--- CHUNK: $chunk');
        out.writeln(cleaned);
        out.writeln('LENGTH: ${cleaned.length} chars');
        out.writeln('');
      }
    }
  } catch (e, st) {
    out.writeln('Eval failed: $e\n$st');
  } finally {
    service.stop();
  }
  final path = '/tmp/opencode/text-tutor-explain-prompt-eval.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
