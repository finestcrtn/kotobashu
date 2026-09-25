// ─ Translation-tool QC v2 — hard-rule prompt search ─────────────────────────
// Drives the REAL app pipeline (LocalLlmService llama-server + LlmClient, the
// exact path the translate tool uses at runtime: system = prompt with {msg}
// filled, user = raw message, stream:false, temp 0.1) and SCORES every output
// programmatically:
//   * leftoverJP : any kana/kanji in the output → FAIL (user's complaint)
//   * romaji     : Latin transliterations (arigatou, konnichiwa…) or latin
//                  text in parentheses/brackets → FAIL (user's complaint)
//   * enPreserve : required English phrases must appear unchanged
//   * fullEN     : all-English probes must come back EXACTLY as-is
//   * clean      : no commentary / quotes-wrapped output / "Here is…"
//
//   dart run tool/translate_qc.dart
import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

/// Candidate translate system prompts. All must: translate Japanese→English,
/// leave English untouched, output the FULL message in all-English with NO
/// leftover kana/kanji and NO romaji/furigana/annotations.
const _prompts = <String, String>{
  // Baseline = current baked prompt (expected to FAIL on leftoverJP/romaji).
  'P6-keepEN': 'Translate each Japanese portion of the following message into '
      'English, inserting the translation in place. Do not alter any English '
      'portion. Your reply must be the complete original message rendered '
      'fully in English.\n\nMessage: {msg}',

  // Master-prompt style (invoke hard rules): HARD RULE markers + WRONG/RIGHT.
  'P7-hard': 'You are a strict translation tool. The user gives you a message '
      'that mixes Japanese and English. You return ONLY the fully translated '
      'English version.\n\n'
      'CRITICAL RULES:\n'
      '- HARD RULE: Every Japanese part must be translated. Your output must '
      'contain NO kana and NO kanji — zero Japanese characters.\n'
      '- HARD RULE: NEVER add romaji, furigana, or pronunciation helpers next '
      'to the text.\n'
      '  WRONG: ありがとうございます (arigatou gozaimasu)\n'
      '  WRONG: ありがとうございます arigatou gozaimasu\n'
      '  RIGHT: Thank you very much\n'
      '- HARD RULE: NEVER use brackets, parentheses, or special characters. '
      'No ( ), [ ], { }.\n'
      '- HARD RULE: English parts stay exactly as-is, in place.\n'
      '- HARD RULE: Your output is the COMPLETE original message in English — '
      'same order, nothing dropped, nothing extra.\n\n'
      'Message: {msg}',

  // P6 core + hard-rule block appended.
  'P10-keepEN-hard': 'Translate each Japanese portion of the following message '
      'into English, inserting the translation in place. Do not alter any '
      'English portion. Your reply must be the complete original message '
      'rendered fully in English.\n\n'
      'HARD RULES:\n'
      '- HARD RULE: Every Japanese character must be translated. Your output '
      'MUST contain ZERO Japanese characters — no kana, no kanji, nothing '
      'left in Japanese.\n'
      '- HARD RULE: NEVER add romaji, furigana, or Latin-letter pronunciation. '
      'Never write "arigatou gozaimasu", never write "konnichiwa".\n'
      '- HARD RULE: NEVER use brackets or parentheses — no ( ), [ ], { }. No '
      'annotations, no asides, no explanations.\n'
      '- HARD RULE: Keep every English part of the original exactly as it '
      'was, in place.\n'
      '- HARD RULE: Output the complete message only — nothing added, nothing '
      'omitted, no commentary.\n\n'
      'WRONG: ありがとうございます (arigatou gozaimasu)\n'
      'WRONG: ありがとうございます arigatou gozaimasu\n'
      'WRONG: 今日はいい天気ですね。It is nice weather today.\n'
      'RIGHT: It is nice weather today. Thank you very much.\n\n'
      'Message: {msg}',

  'P8-minimal-hard': 'Translate this message fully into English. Leave ZERO '
      'Japanese characters in your output. Do not use romaji or furigana. Do '
      'not use parentheses or brackets. Keep all English parts exactly as '
      'they are. Output only the complete translated message.\n\n'
      'HARD RULE: if any kana or kanji remains in your reply, you failed.\n\n'
      'Message: {msg}',

  'P11-invoke': 'Fully translate every Japanese part of this message to '
      'English. No romaji. No furigana. No parentheses. No Japanese '
      'characters may remain. English stays unchanged. Return only the full '
      'translated message.\n\nMessage: {msg}',

  'P12-echo-free': 'Reproduce the following message in English. Translate '
      'every Japanese word and sentence. Do NOT keep or repeat any Japanese — '
      'the translation replaces it. Do NOT add the original Japanese text, '
      'romaji, or pronunciation in parentheses. Leave English text unchanged. '
      'Output only the result.\n\nMessage: {msg}',

  'P13-ultra': 'You are a professional English translator. Translate the '
      'entire message below into natural English.\n\n'
      'HARD RULES (violating any one of them fails the job):\n'
      '- ZERO Japanese characters may appear in your output. No hiragana, no '
      'katakana, no kanji. Nothing. Not even one.\n'
      '- ZERO romaji. Never write Japanese words using Latin letters: never '
      '"arigatou", "gozaimasu", "hai", "un", "konnichiwa", "yabai", '
      '"sugoi", "kawaii", "daijoubu", "tanoshii", or any other '
      'transliteration. English letters are for English words only.\n'
      '- ZERO annotations. No parentheses, no brackets, no furigana, no '
      'readings, no "meaning" explanations, no notes of any kind.\n'
      '- Every English word of the original is copied unchanged.\n'
      '- The output is the complete message, fully in English, word for word '
      'in the same order — not a summary, not an explanation.\n\n'
      'WRONG: Thanks! ありがとうございます (arigatou gozaimasu)\n'
      'WRONG: Thanks! arigatou gozaimasu\n'
      'RIGHT: Thanks! Thank you very much.\n\n'
      'Message: {msg}',

  'P14-scope': 'Your only job is to translate Japanese text to English. '
      'Translate EVERY single Japanese character in the message, no matter '
      'how short. An untranslated Japanese word is a failure. Never use '
      'romaji or Latin transliteration of Japanese words. Never add '
      'parentheses or footnotes. Keep English as-is. Output only the '
      'complete translated message.\n\nMessage: {msg}',
};

/// Probe: [full] is the raw message (what the tool receives); [minEN] are
/// English fragments that must appear unchanged; [expectEN] is true when the
/// input is 100% English and must return byte-identical.
const _messages = <String, ({String full, List<String> minEN, bool expectEN})>{
  // The user's exact failure class: gratitude / casual interjections.
  'gratitude1': (
    full: 'ありがとうございます。 That really helps. 助かりました。',
    minEN: ['That really helps'],
    expectEN: false,
  ),
  'gratitude2': (
    full: '本当にありがとうございます。 I appreciate it. またよろしくお願いします。',
    minEN: ['I appreciate it'],
    expectEN: false,
  ),
  'interj1': (
    full: 'うん、いいね。 That works for me. 行ってみよう。',
    minEN: ['That works for me'],
    expectEN: false,
  ),
  'interj2': (
    full: 'まじで？ That is wild. やばい。',
    minEN: ['That is wild'],
    expectEN: false,
  ),
  'teach1': (
    full: '大丈夫。 It is fine, do not worry. ゆっくりでいいよ。',
    minEN: ['It is fine, do not worry'],
    expectEN: false,
  ),
  'fullJP1': (
    full: '今日はいい天気ですね。 散歩に行きましょう。',
    minEN: <String>[],
    expectEN: false,
  ),
  'fullJP2': (
    full: '昨日、友達と映画を見ました。 とても面白かったです。',
    minEN: <String>[],
    expectEN: false,
  ),
  'katakana': (
    full: 'ラーメンを食べたいです。 コーヒーはいかがですか。',
    minEN: <String>[],
    expectEN: false,
  ),
  'numbers': (
    full: '部屋は302号室です。 3階にあります。 エレベーターの近くです。',
    minEN: <String>['302', '3'],
    expectEN: false,
  ),
  'fullEN1': (
    full: 'I love this. It is beautiful and amazing.',
    minEN: <String>[],
    expectEN: true,
  ),
  'fullEN2': (
    full: 'Room 302 is on the third floor, near the elevator.',
    minEN: <String>[],
    expectEN: true,
  ),
};

/// Known romaji transliterations that must NEVER appear (Latin spellings of
/// Japanese words — exactly the "(arigatou gozaimasu)" complaint).
const _romajiTokens = <String>[
  'arigatou', 'gozaimasu', 'konnichiwa', 'konbanwa', 'onegaishimasu',
  'sayounara', 'sayonara', 'majide', 'mazide', 'yabai', 'sugoi', 'kawaii',
  'daijoubu', 'daijobu', 'genki', 'sumimasen', 'gomen', 'wakarimashita',
  'oishii', 'tabemasu', 'ikimashou', 'tanoshii', 'omoshiroi', 'nihongo',
  'doumo', 'mendokusai', 'shouganai', 'chotto', 'benkyou', 'muzukashii',
  'omatase', 'yoroshiku', 'sugoku', 'hontouni', 'suteki', 'okaeri',
  'otsukaresama', 'ganbatte', 'shinu', 'aishiteru', 'daisuki', 'hontoni',
];

/// App-side `_clean` equivalent: trim + strip one enclosing quote pair.
String _cleanApp(String raw) {
  var t = raw.trim();
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith('「') && t.endsWith('」')) ||
          (t.startsWith("'") && t.endsWith("'")))) {
    t = t.substring(1, t.length - 1).trim();
  }
  return t;
}

bool _hasLeftoverJapanese(String s) {
  final p = ScriptCheck.profileOf(s);
  return p.kana > 0 || p.kanji > 0;
}

bool _hasRomaji(String s) {
  // A known romaji token as a whole word (boundaries prevent false hits like
  // "un" inside "until" or "hai" inside "hair").
  final lower = ' ${s.toLowerCase()} ';
  for (final t in _romajiTokens) {
    if (lower.contains(' $t ') ||
        lower.contains(' $t,') ||
        lower.contains(' $t.') ||
        lower.contains(' $t!') ||
        lower.contains(' $t?')) {
      return true;
    }
  }
  // Latin text inside parentheses/brackets (annotation "word (reading)").
  final re = RegExp(r'[\(（\[［][A-Za-z]{2,}[\)）\]］]');
  if (re.hasMatch(s)) return true;
  return false;
}

bool _hasBracketsOrParens(String s) =>
    s.contains('(') || s.contains(')') || s.contains('[') || s.contains(']');

void main() async {
  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: _devModelPath,
    gpuLayers: 99,
    contextSize: 4096,
    threads: 12,
  );
  stdout.writeln('LOCAL SERVER: $baseUrl\n');

  final client = LlmClient(
    baseUrl: baseUrl,
    model: 'gemma-4-E4B-it-QUASAR-Q4_0',
    streaming: false,
  );
  client.temperature = 0.1; // runtime parity with translateToEnglish
  await client.chatCompletion(
    messages: [
      {'role': 'user', 'content': 'Hello.'},
    ],
    stream: false,
  );

  final score = <String, Map<String, List<String>>>{}; // prompt -> probe -> fails
  final outFile = File(
    '${Platform.environment['TMPDIR'] ?? '/tmp/opencode'}/translate_qc_out.txt',
  )..createSync(recursive: true);
  final dump = outFile.openWrite()..writeln('TRANSLATE QC v2 — raw outputs');

  for (final entry in _prompts.entries) {
    final pname = entry.key;
    score[pname] = {};
    stdout.writeln('━━━━━ $pname ━━━━━');
    for (final m in _messages.entries) {
      final name = m.key;
      final probe = m.value;
      final sys = entry.value.replaceAll('{msg}', probe.full);
      String raw;
      try {
        raw = await client.chatCompletion(
          messages: [
            {'role': 'system', 'content': sys},
            {'role': 'user', 'content': probe.full},
          ],
          stream: false,
        );
      } catch (e) {
        score[pname]![name] = ['ERROR: $e'];
        stdout.writeln('  «$name» ERROR: $e');
        continue;
      }
      final out = _cleanApp(raw);
      final fails = <String>[];

      if (out.trim().isEmpty) {
        fails.add('empty');
      } else {
        if (_hasLeftoverJapanese(out)) {
          fails.add('leftoverJP');
        }
        if (_hasRomaji(out)) {
          fails.add('romaji');
        }
        if (_hasBracketsOrParens(out)) {
          fails.add('brackets');
        }
        final lower = out.toLowerCase();
        if (lower.startsWith('here is') ||
            lower.startsWith('sure') ||
            lower.startsWith('of course') ||
            lower.startsWith('translated') ||
            lower.startsWith('the translated')) {
          fails.add('commentary');
        }
      }
      if (probe.expectEN) {
        if (out.trim() != probe.full.trim()) {
          fails.add('fullEN-not-identical');
        }
      } else {
        for (final e in probe.minEN) {
          if (!out.contains(e)) fails.add('missingEN:$e');
        }
      }

      score[pname]![name] = fails;
      dump.writeln('\n«$pname|$name»');
      dump.writeln('  IN : ${probe.full}');
      dump.writeln('  OUT: ${out.replaceAll('\n', ' ⏎ ')}');
      dump.writeln('  FAILS: ${fails.isEmpty ? "none ✅" : fails.join(", ")}');
      stdout.writeln('  «$name» ${fails.isEmpty ? "✅" : "❌ ${fails.join(', ')}"}'
          '\n    IN : ${probe.full}'
          '\n    OUT: ${out.replaceAll('\n', ' ⏎ ')}');
    }
    stdout.writeln();
  }
  await dump.flush();
  await dump.close();

  stdout.writeln('\n════════ SCOREBOARD ════════');
  final ranking = <(String, int, int)>[];
  for (final entry in score.entries) {
    var pass = 0;
    for (final f in entry.value.values) {
      if (f.isEmpty) pass++;
    }
    ranking.add((entry.key, pass, entry.value.length));
    stdout.writeln(
        '${entry.key}: $pass/${entry.value.length} probes clean'
        '${pass == entry.value.length ? '  ★ WINNER' : ''}');
  }
  ranking.sort((a, b) => b.$2.compareTo(a.$2));
  stdout.writeln('\nRaw outputs written to $outFile');
  stdout.writeln('DONE-QC');
  await local.stop();
  exit(0);
}