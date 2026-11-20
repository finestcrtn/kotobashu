// Prompt-injection experiment: Japanese reading annotations on LLM lookup cards.
//
// Compares three injectors on easy kanji, hard/multi-reading kanji and kana-only
// words. The chosen injector is applied at runtime ONLY when the active pair's
// target is Japanese (never for Spanish, French, etc.).
//
//   dart run tool/japanese_annotation_probe.dart
//
// Report: <temp>/opencode/japanese-annotation-probe.txt
library;

import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/word_lookup_prompt.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const model =
    r'C:\Users\kusoge\AppData\Local\com.kotoba\kotoba\models\llm\gguf\gemma-4-E4B-it-QUASAR-Q4_0.gguf';
const runtimeRoot =
    r'C:\Users\kusoge\AppData\Local\com.kotoba\kotoba\models\runtime';

const hiraganaKanjiOnly = '''

JAPANESE READINGS (only for the ja target):
- If the clicked word contains KANJI, add one extra line at the very end:
READING: <the correct reading of the word in HIRAGANA>
- If the clicked word is already kana only, do NOT add a READING line at all.
- Never use romaji in READING.''';

const romajiAlways = '''

JAPANESE READINGS (only for the ja target):
- Always add one extra line at the very end:
READING: <the pronunciation of the clicked word in ROMAJI (Latin letters)>
- Write it even when the word is already kana: just romanise what you see.
- This line is a pronunciation helper, not a translation. Continue writing the meaning in the native language.''';

const hiraganaAlways = '''

JAPANESE READINGS (only for the ja target):
- Always add one extra line at the very end:
READING: <the reading of the clicked word in HIRAGANA>
- When the word is already kana, repeat it as the reading.
- Never use romaji in READING.''';

class _Case {
  const _Case(this.word, this.sentence);
  final String word;
  final String sentence;
}

const cases = <_Case>[
  _Case('銀行', '昨日銀行に行ってお金を下ろしました。'),
  _Case('食べる', '毎朝パンを食べる。'),
  _Case('とても', 'この映画はとてもおもしろいです。'),
  _Case('行った', '昨日どこに行った？'),
  _Case('出来る', 'この問題は出来ると思う。'),
  _Case('明日', '明日は天気がいいかな。'),
  _Case('今日', '今日は忙しい。'),
  _Case('重い', 'この荷物は重い。'),
  _Case('勉強', '毎日日本語の勉強をする。'),
  _Case('これ', 'これは何？'),
];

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
    final variants = <String, String>{
      'hiragana-kanji-only': hiraganaKanjiOnly,
      'romaji-always': romajiAlways,
      'hiragana-always': hiraganaAlways,
    };
    for (final entry in variants.entries) {
      out.writeln('===== ${entry.key} =====');
      final prompt = fillWordLookupPrompt(
        '$wordLookupPrompt${entry.value}',
        nativeLanguage: 'Russian',
        targetLanguage: 'Japanese',
        sentence: '',
        word: '',
      );
      for (final c in cases) {
        final filled = fillWordLookupPrompt(
          '$wordLookupPrompt${entry.value}',
          nativeLanguage: 'Russian',
          targetLanguage: 'Japanese',
          sentence: c.sentence,
          word: c.word,
        );
        // The base prompt already has the slots filled; use the fully filled
        // version built above for the static text and replace the two dynamic
        // slots in the copy that still has them.
        final usable = filled.replaceAll('{sentence}', c.sentence)
            .replaceAll('{word}', c.word);
        final raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': usable},
            {'role': 'user', 'content': c.word},
          ],
          stream: false,
          temperature: 0.1,
          maxTokens: 160,
        );
        out.writeln('${c.word} | ${raw.trim().replaceAll('\n', ' / ')}');
      }
      out.writeln('static chars: ${prompt.length}');
      out.writeln('');
    }
  } catch (e, st) {
    out.writeln('FAILED $e\n$st');
  } finally {
    await service.stop();
  }
  final path =
      r'C:\Users\kusoge\AppData\Local\Temp\opencode\japanese-annotation-probe.txt';
  await File(path).writeAsString(out.toString());
  stdout.writeln('report: $path');
}
