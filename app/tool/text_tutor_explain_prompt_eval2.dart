// Manual evaluation of grammar-focused TextTutor explain prompts (round 2).
//
//   dart run tool/text_tutor_explain_prompt_eval2.dart [--model path] [--only 1,2]
//
// Three chunks x several prompt designs, printed for human reading.
// Report: /tmp/opencode/text-tutor-explain-prompt-eval2.txt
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
  'コソコソして隠したがったって',
  '「私らしさ」って武器へと変えて切り開いていけ',
  'お兄さんが私達を捨てた事を、非難はしませんし責める権利もありません。',
];

/// V1 — brick breakdown with grammar/form notes (main-app explain shape).
const _v1 = '''You are a concise {target} tutor. Explain the {target} text to a learner who speaks {native} by breaking it into meaningful building blocks that show BOTH meaning and grammar. Reply in {native} only.

For each building block write one line in this exact shape:
{target block} - meaning; its grammatical role and how its form works here.
Rules:
- Cover the blocks in the order they appear. Group words that belong together.
- In the role note explain the grammar function: particle function, verb/adjective form (dictionary form, te-form, past, negative, volitional, conditional, imperative, polite/plain), conjugation or contraction, tense, and what the block does in the sentence. Name the dictionary form when a conjugated form is non-obvious.
- Unpack tricky endings into their parts so the learner sees where they come from (for example a contraction or a suffix attached to a verb stem).
- Do not write an introduction, a summary sentence, or a closing line. Start directly with the first block.
- Explain in {native}; quote only the {target} block in {target}.
{script_rules}

Text: {msg}''';

/// V2 — natural meaning first, then a grammar-aware breakdown.
const _v2 = '''You are a {target} tutor. Reply in {native} only.

First state what the {target} text means in natural {native} — give the meaning directly, never with a fixed opener like "The overall meaning is". Then explain the grammar and function of its parts so the learner understands how the line is built. For each important part write a line:
{target piece} - what it means here; its grammar form/role (particle, verb form, ending, contraction, tense, register).
Do not just translate. Unpack conjugated or contracted forms into the pieces they come from (dictionary form, stem, suffix). Skip trivial pieces. Keep it compact — no intro or closing commentary. Write only the {target} piece in {target}; explain in {native}.
{script_rules}

Text: {msg}''';

/// V3 — natural teacher walkthrough in prose, grammar-focused.
const _v3 = '''You are a {target} tutor helping a learner understand one line of {target} text. Reply in {native} only.

Explain the line in natural {native} prose so the learner understands BOTH what it means and how its grammar works. Write like a teacher talking a student through it; do not use a template or a fixed opening phrase.
- Say what the line means, then explain the important parts in the order they appear.
- For verbs and adjectives, explain the form used and where it comes from: te-form, past, negative, conditional, imperative, polite vs plain, contractions, attached suffixes.
- For particles and endings, explain what function they perform in this sentence.
- Quote short {target} fragments; keep the explanation complete but focused — do not just translate.
{script_rules}

Text: {msg}''';

/// V4 — short meaning line + numbered grammar notes, strongly form-focused.
const _v4 = '''You are a {target} grammar tutor. Reply in {native} only.

Explain this {target} text for a learner. Begin with its meaning in {native} in one short direct line (no canned opener). Then explain the grammar that builds it.

For every meaningful part, write:
{target piece} - meaning; grammar form and function here.
- Always identify the form of conjugated words and how they are made from the dictionary form (stem, te-form, negative, past, conditional, imperative, contractions such as 〜たって, attached suffixes like 〜がる).
- Explain each particle's job and how the parts connect.
- Do not skip a part that changes the meaning or grammar. Do not write a summary or closing line.
- Write only the {target} piece in {target}; explain in {native}.
{script_rules}

Text: {msg}''';

Future<void> main(List<String> args) async {
  var model = _defaultModel;
  Set<int>? only;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--model' && i + 1 < args.length) model = args[i + 1];
    if (args[i] == '--only' && i + 1 < args.length) {
      only = args[i + 1].split(',').map(int.parse).toSet();
    }
  }
  final variants = <int, (String, String)>{
    1: ('V1 brick breakdown + grammar', _v1),
    2: ('V2 meaning + grammar pieces', _v2),
    3: ('V3 natural teacher prose', _v3),
    4: ('V4 meaning + form notes', _v4),
  };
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
    for (final entry in variants.entries) {
      if (only != null && !only.contains(entry.key)) continue;
      final (label, template) = entry.value;
      out.writeln('########## $label ##########');
      final sys = fillTextTutorPrompt(
        template,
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
  final path = '/tmp/opencode/text-tutor-explain-prompt-eval2.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
