// Round 3 explain-prompt evaluation: add explicit grammar decomposition rules
// (Japanese-only guide) and compare 4 prompt designs on the same 3 chunks.
//
//   dart run tool/text_tutor_explain_prompt_eval3.dart
// Report: /tmp/opencode/text-tutor-explain-prompt-eval3.txt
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

const _jaGuide = '''
JAPANESE GRAMMAR DECOMPOSITION GUIDE (use carefully, do not guess):
- For every verb or adjective, name the dictionary form you are sure of, then strip the endings from the end ONE AT A TIME and explain each one's function.
- する has the te-form して (connects actions / "doing ... and"): an adverb or noun + して is often NOUN + する in te-form.
- Common endings to recognize: 〜て/〜で (te-form: connects actions or gives a reason), 〜た/〜だ (past), 〜ない (negative), 〜ます (polite), 〜たい (want to), 〜たがる (want to — attaches to the masu-stem; past 〜たがった), 〜たって/だって (casual "even if / even though", after a past form), 〜ていく (go on doing / continue), imperative 〜え/〜ろ, 〜ば/〜たら/〜なら (conditional), 〜れる/〜られる (passive/potential), 〜せる/〜させる (causative).
- Suffixes stack: e.g. 行きたがった = 行く + たがる (wants to go) + た (past): "wanted to go". 行ったって = 行く + た (past) + って (even if): "even if [someone] goes".
- Attached suffixes and contractions must be unpacked, not treated as one mysterious word.
- Participles/noun modifiers: 〜こと/〜の nominalize a clause; 〜さ turns an adjective into a noun ("-ness"); 〜らしさ means "typical of / -like quality".
- Do not invent a dictionary form or say "unknown". Use the forms you can justify.
''';

const _rules = '''{script_rules}
$_jaGuide''';

/// G1 — brick breakdown with grammar decomposition.
const _g1 = '''You are a concise {target} tutor. Explain the {target} text to a learner who speaks {native} by breaking it into meaningful building blocks that show BOTH meaning and grammar. Reply in {native} only.

For each building block write one line:
{target block} - meaning; its grammar form/function and how the form is built here.
Rules:
- Cover every meaningful block in order. Do not skip grammar endings or particles.
- In the note explain the grammar function: particle function, verb/adjective form and what each suffix contributes, tense, register, contractions.
- Do not write an introduction, summary sentence, or closing line. Start directly with the first block.
- Quote only the {target} block in {target}; explain in {native}.
{rules}

Text: {msg}''';

/// G2 — meaning line + grammar pieces.
const _g2 = '''You are a {target} tutor. Reply in {native} only.

Start with the meaning of the {target} text in one natural {native} sentence — give it directly, never with a canned opener like "The overall meaning is". Then explain the grammar and function of its parts:
{target piece} - what it means here; its grammar form, what each suffix does, and the role it plays in the sentence.
Rules:
- Do not just translate. Explain how conjugated/contracted forms are built from their dictionary form, step by step.
- Explain each particle's job and how the parts connect.
- Skip nothing that changes meaning or grammar. Write no closing commentary.
{rules}

Text: {msg}''';

/// G3 — natural teacher prose with explicit decomposition.
const _g3 = '''You are a {target} tutor helping a learner understand one line of {target} text. Reply in {native} only.

Explain the line in natural {native} prose so the learner understands BOTH what it means and how its grammar works. Write like a teacher talking a student through it; no template and no fixed opening phrase.
- Say what the line means, then go through the important parts in order.
- For every verb/adjective: give the dictionary form and explain each suffix/ending step by step. For particles and endings, explain the function they perform here.
- Quote short {target} fragments. Be complete but focused — do not just translate.
{rules}

Text: {msg}''';

/// G4 — short meaning + numbered grammar notes, form-focused.
const _g4 = '''You are a {target} grammar tutor. Reply in {native} only.

Explain this {target} text for a learner. Give its meaning in {native} in one short direct line (no canned opener). Then explain the grammar that builds it.

For every meaningful part write:
{target piece} - meaning; grammar form and function here.
Rules:
- For every conjugated word, identify the dictionary form and how each suffix builds the form used here.
- Explain each particle's job and how parts connect.
- Cover all meaningful parts; no summary or closing line.
{rules}

Text: {msg}''';

/// G5 — refined G4: direct meaning + grouped key blocks, core grammar.
const _g5 = '''You are a {target} tutor. Reply in {native} only.

Explain this {target} text for a learner so they understand what it means and how the sentence is built.

First give its meaning in natural {native} in one direct sentence — never with a canned opener like "The overall meaning is". State who does what to whom exactly as in the text; do not swap subject and object.

Then explain the key building blocks in the order they appear, one per line:
{target block} - meaning; its grammar form and the function it performs here.
- Group a particle or ending with the word it belongs to when they work together; do not list every tiny particle as its own line.
- For important conjugated or contracted words, name the dictionary form and unpack the main endings step by step, so the learner sees how the form is built.
- Explain particle functions, tense, politeness and connecting forms where they matter.
- Skip trivia; cover everything that carries meaning or grammar. No introduction or closing commentary.
{rules}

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
  final fullRules =
      '${textTutorJapaneseScriptRules.replaceAll('{script_rules}', '')}\n$_jaGuide';
  final variants = <int, (String, String)>{
    1: ('G1 brick breakdown + grammar decomposition', _g1),
    2: ('G2 meaning + grammar pieces', _g2),
    3: ('G3 natural teacher prose + decomposition', _g3),
    4: ('G4 meaning + form notes', _g4),
    5: ('G5 refined: meaning + grouped key blocks', _g5),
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
      for (final chunk in _chunks) {
        final filled = fillTextTutorPrompt(
          template,
          nativeLanguage: 'English',
          targetLanguage: 'Japanese',
          targetCode: 'ja',
          msg: chunk,
        ).replaceAll('{rules}', fullRules);
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': filled},
            {'role': 'user', 'content': chunk},
          ],
          stream: false,
          temperature: 0.2,
          maxTokens: 650,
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
  final path = '/tmp/opencode/text-tutor-explain-prompt-eval3.txt';
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(out.toString());
  stdout.write(out.toString());
  stdout.writeln('Report: $path');
}
