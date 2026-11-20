// Real-model QA + prompt search for the universal word-lookup tool.
//
// Drives the installed local model with the EXACT call shape the app uses and
// prints the raw answers for several pairs, words and sentences. Three prompt
// variants are compared on a representative subset so the shipped prompt is
// chosen by observed output, not by taste.
//
//   dart run tool/llm_lookup_probe.dart
//
// Report: <temp>/opencode/llm-lookup-probe.txt
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/lookup_reply.dart';
import 'package:kotoba/src/core/brain/prompts/word_lookup_prompt.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const model =
    r'C:\Users\kusoge\AppData\Local\com.kotoba\kotoba\models\llm\gguf\gemma-4-E4B-it-QUASAR-Q4_0.gguf';
const runtimeRoot =
    r'C:\Users\kusoge\AppData\Local\com.kotoba\kotoba\models\runtime';

class _Case {
  const _Case(this.id, this.native, this.target, this.word, this.sentence);
  final String id;
  final String native;
  final String target;
  final String word;
  final String sentence;
}

const cases = <_Case>[
  _Case('ru-jp/bank', 'ru', 'ja', '銀行', '昨日銀行に行ってお金を下ろしました。'),
  _Case('ru-jp/very', 'ru', 'ja', 'とても', 'この映画はとてもおもしろいです。'),
  _Case('ru-jp/eat', 'ru', 'ja', '食べて', 'もう昼ご飯を食べてしまった。'),
  _Case('ru-jp/native-tap', 'ru', 'ja', 'привет', 'Привет, как дела?'),
  _Case('en-de/bank', 'en', 'de', 'Bank', 'Ich gehe zur Bank, um Geld abzuheben.'),
  _Case('en-de/aktuell', 'en', 'de', 'aktuell', 'Das ist aktuell nicht gut.'),
  _Case('en-de/native-tap', 'en', 'de', 'hello', 'Hello, how are you?'),
  _Case('en-es/banco', 'en', 'es', 'banco', 'El banco está cerrado hoy.'),
  _Case('en-es/actual', 'en', 'es', 'actual', 'El actual presidente llegó ayer.'),
  _Case('en-es/native-tap', 'en', 'es', 'hello', 'Hello, how are you?'),
  _Case('en-ko/bank', 'en', 'ko', '은행', '어제 은행에 갔어요.'),
  _Case('en-ko/good', 'en', 'ko', '좋아요', '이 영화가 좋아요.'),
  _Case('en-fr/banque', 'en', 'fr', 'banque', 'Je vais à la banque ce matin.'),
  _Case('en-it/banca', 'en', 'it', 'banca', 'Vado in banca stamattina.'),
  _Case('en-pt/banco', 'en', 'pt', 'banco', 'Vou ao banco esta manhã.'),
];

const extraStrict = '''

EXTRA HARD RULES (highest priority):
- The MEANING line must contain ONLY {native} words. If you catch yourself writing {target} in it, rewrite it.
- The clicked word itself must never be repeated in MEANING or ALSO.
- Never output a sentence. MEANING is at most four words plus one short gloss after a semicolon.
- If the clicked word is {native}, output exactly: (none)
''';

Future<void> main() async {
  final out = StringBuffer();
  final service = LocalLlmService(
    runtime: LlamaRuntimeLocator(runtimeRoot: runtimeRoot),
  );
  try {
    final url = await service.start(
      modelPath: model,
      gpuLayers: 0,
      contextSize: 4096,
      threads: 10,
    );
    final client = LlmClient(baseUrl: url, streaming: false);

    Future<String> ask(_Case c, String prompt) async {
      final filled = fillWordLookupPrompt(
        prompt,
        nativeLanguage: _nameOf(c.native),
        targetLanguage: _nameOf(c.target),
        sentence: c.sentence,
        word: c.word,
      );
      return client.chatCompletion(
        messages: [
          {'role': 'system', 'content': filled},
          {'role': 'user', 'content': c.word},
        ],
        stream: false,
        temperature: 0.1,
        maxTokens: 160,
      );
    }

    // 1. Prompt comparison on a small, diverse subset.
    final compare = cases
        .where((c) => c.id == 'ru-jp/bank' ||
            c.id == 'en-de/bank' ||
            c.id == 'en-es/banco')
        .toList();
    final variants = <String, String>{
      'A-current': wordLookupPrompt,
      'B-strict': '$wordLookupPrompt$extraStrict',
      'C-no-pos': wordLookupPrompt.replaceAll(
        'POS: <part of speech>\n',
        '',
      ),
    };
    out.writeln('===== PROMPT COMPARISON =====');
    for (final entry in variants.entries) {
      out.writeln('\n--- ${entry.key} ---');
      for (final c in compare) {
        final raw = await ask(c, entry.value);
        final parsed = parseWordLookup(raw, sourceWord: c.word);
        out.writeln('${c.id} | word=${c.word}');
        out.writeln(raw.trim().replaceAll('\n', ' / '));
        out.writeln('parsed: ${parsed?.senses.join(' | ') ?? 'NULL'} '
            'pos=${parsed?.pos ?? '-'}');
      }
    }

    // 2. All pairs with the shipped prompt (A).
    out.writeln('\n===== ALL PAIRS, SHIPPED PROMPT =====');
    for (final c in cases) {
      final raw = await ask(c, wordLookupPrompt);
      final parsed = parseWordLookup(raw, sourceWord: c.word);
      final ok = parsed != null && parsed.meaning.isNotEmpty;
      out.writeln('${c.id} | ${ok ? 'CARD' : 'NO-CARD'} | ${raw.trim().replaceAll('\n', ' / ')}');
      if (parsed != null) {
        out.writeln('   -> ${parsed.senses.join(' | ')} (pos=${parsed.pos ?? '-'})');
      }
    }
  } catch (e, st) {
    out.writeln('FAILED $e\n$st');
  } finally {
    await service.stop();
  }
  final path = r'C:\Users\kusoge\AppData\Local\Temp\opencode\llm-lookup-probe.txt';
  await File(path).writeAsString(out.toString());
  stdout.writeln('report: $path');
}

String _nameOf(String code) => switch (code) {
      'ru' => 'Russian',
      'en' => 'English',
      'ja' => 'Japanese',
      'de' => 'German',
      'es' => 'Spanish',
      'fr' => 'French',
      'ko' => 'Korean',
      'it' => 'Italian',
      'pt' => 'Portuguese',
      _ => code,
    };
