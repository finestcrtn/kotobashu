// ─ Translation-tool QC v3 — repeat-sampling hardening ───────────────────────
// Screens the top prompt candidates with EVERY probe repeated N times (default
// 3) against the REAL model, so "never gets it wrong" is statistically backed
// instead of a single lucky sample. Winner = a prompt with ZERO dirty outputs
// across ALL repeats (dirty = leftover kana/kanji, romaji tokens, "(reading)"
// annotations, brackets, missing English, altered full-English input).
//
//   dart run tool/translate_qc3.dart                # all prompts, 3 repeats
//   dart run tool/translate_qc3.dart --only P13,P10 # a few prompts only
//   dart run tool/translate_qc3.dart --repeats 5    # harder statistical bar
import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

const _prompts = <String, String>{
  'P6-keepEN': 'Translate each Japanese portion of the following message into '
      'English, inserting the translation in place. Do not alter any English '
      'portion. Your reply must be the complete original message rendered '
      'fully in English.\n\nMessage: {msg}',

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

  'P8-minimal-hard': 'Translate this message fully into English. Leave ZERO '
      'Japanese characters in your output. Do not use romaji or furigana. Do '
      'not use parentheses or brackets. Keep all English parts exactly as '
      'they are. Output only the complete translated message.\n\n'
      'HARD RULE: if any kana or kanji remains in your reply, you failed.\n\n'
      'Message: {msg}',

  'P14-scope': 'Your only job is to translate Japanese text to English. '
      'Translate EVERY single Japanese character in the message, no matter '
      'how short. An untranslated Japanese word is a failure. Never use '
      'romaji or Latin transliteration of Japanese words. Never add '
      'parentheses or footnotes. Keep English as-is. Output only the '
      'complete translated message.\n\nMessage: {msg}',
};

/// Probes cover real LLM-A output shapes: gratitude, casual interjections,
/// single interjections, full-width punctuation, longer polite Japanese,
/// parentheses already inside the input, numbers, and pure-English input
/// (must stay byte-identical — though the app skips those at runtime).
const _messages = <String, ({String full, List<String> minEN, bool expectEN})>{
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
  'interjShort': (
    full: 'うん。 いいね！',
    minEN: <String>[],
    expectEN: false,
  ),
  'haiKotoba': (
    full: 'はい、そうです。 そうですよ！',
    minEN: <String>[],
    expectEN: false,
  ),
  'longPolite': (
    full: 'こんばんは、お元気ですか。 今日は仕事が忙しかったです。 '
        'でも、あなたと話せて嬉しいです。',
    minEN: <String>[],
    expectEN: false,
  ),
  'parenIn': (
    full: '大丈夫です。 It means no problem. 本当に大丈夫だよ。',
    minEN: ['It means no problem'],
    expectEN: false,
  ),
  'fullWidth': (
    full: 'すごい！ 最高だね！！ また明日ね！',
    minEN: <String>[],
    expectEN: false,
  ),
  'mixedLong': (
    full: 'Yesterday was great. 楽しかったね。 We should do it again sometime. '
        'また行きたいな。',
    minEN: ['Yesterday was great', 'We should do it again sometime'],
    expectEN: false,
  ),
  'kantan': (
    full: 'カンタンです。 むずかしくないよ。',
    minEN: <String>[],
    expectEN: false,
  ),
  'teachLong': (
    full: 'So 大丈夫 means "it is fine". Try using it: 大丈夫です。 '
        'Yeah exactly like that. いいね！',
    minEN: ['it is fine', 'exactly like that'],
    expectEN: false,
  ),
  'praise': (
    full: 'Great! すごいね。 You are getting good. がんばって！',
    minEN: ['You are getting good'],
    expectEN: false,
  ),
  'story': (
    full: '昨夜は大雨だったよ。 I got soaked. もう、最悪だった。',
    minEN: ['I got soaked'],
    expectEN: false,
  ),
  'genkiQ': (
    full: 'お元気ですか。 元気ですよ！ おかげさまでね。',
    minEN: <String>[],
    expectEN: false,
  ),
  'honorific': (
    full: '先生、お疲れさまです。 今日の授業、ありがとうございました。',
    minEN: <String>[],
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

const _romajiTokens = <String>[
  'arigatou', 'gozaimasu', 'konnichiwa', 'konbanwa', 'onegaishimasu',
  'sayounara', 'sayonara', 'majide', 'mazide', 'yabai', 'sugoi', 'kawaii',
  'daijoubu', 'daijobu', 'genki', 'sumimasen', 'gomen', 'wakarimashita',
  'oishii', 'tabemasu', 'ikimashou', 'tanoshii', 'omoshiroi', 'nihongo',
  'doumo', 'mendokusai', 'shouganai', 'chotto', 'benkyou', 'muzukashii',
  'omatase', 'yoroshiku', 'sugoku', 'hontouni', 'suteki', 'okaeri',
  'otsukaresama', 'ganbatte', 'aishiteru', 'daisuki', 'hontoni', 'kantan',
  'muzukashii', 'omoimasu', 'tabemashou', 'ikimashou', 'mite', 'hanasou',
  'daijoubu', 'hontou', 'suteki', 'omoshirokatta', 'tanoshikatta',
];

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

List<String> _check(String out, String full, List<String> minEN, bool expectEN) {
  final fails = <String>[];
  final t = out.trim();
  if (t.isEmpty) {
    fails.add('empty');
    return fails;
  }
  final p = ScriptCheck.profileOf(t);
  if (p.kana > 0 || p.kanji > 0) fails.add('leftoverJP');
  final re = RegExp(r'[\(（\[［][A-Za-z]{2,}[\)）\]］]');
  if (re.hasMatch(t)) fails.add('romajiParen');
  final lower = ' ${t.toLowerCase()} ';
  for (final token in _romajiTokens) {
    final re2 = RegExp('(^|[^a-z])$token([^a-z]|\$)');
    if (re2.hasMatch(lower)) {
      fails.add('romaji:$token');
      break;
    }
  }
  if (t.contains('(') || t.contains(')') || t.contains('[') || t.contains(']')) {
    fails.add('brackets');
  }
  final lw = t.toLowerCase();
  if (lw.startsWith('here is') || lw.startsWith('sure') ||
      lw.startsWith('of course') || lw.startsWith('translated') ||
      lw.startsWith('the translated')) {
    fails.add('commentary');
  }
  if (expectEN) {
    if (t != full.trim()) fails.add('fullEN-not-identical');
  } else {
    for (final e in minEN) {
      if (!t.contains(e)) fails.add('missingEN:$e');
    }
  }
  return fails;
}

void main(List<String> args) async {
  var repeats = 3;
  Set<String>? only;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--repeats' && i + 1 < args.length) {
      repeats = int.parse(args[i + 1]);
    }
    if (args[i] == '--only' && i + 1 < args.length) {
      only = args[i + 1].split(',').toSet();
    }
  }
  final prompts = only == null
      ? _prompts
      : Map.fromEntries(
          _prompts.entries.where((e) => only!.contains(e.key)));

  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: _devModelPath,
    gpuLayers: 99,
    contextSize: 4096,
    threads: 12,
  );
  stdout.writeln('LOCAL SERVER: $baseUrl  repeats=$repeats prompts=${prompts.length}\n');

  final client = LlmClient(
    baseUrl: baseUrl,
    model: 'gemma-4-E4B-it-QUASAR-Q4_0',
    streaming: false,
  );
  client.temperature = 0.1;
  await client.chatCompletion(
    messages: [
      {'role': 'user', 'content': 'Hello.'},
    ],
    stream: false,
  );

  final outFile = File(
    '${Platform.environment['TMPDIR'] ?? '/tmp/opencode'}/translate_qc3_out.txt',
  )..createSync(recursive: true);
  final dump = outFile.openWrite()..writeln('TRANSLATE QC v3 — raw outputs');

  stdout.writeln('═══ PROBE COUNT: ${_messages.length} × repeats $repeats ═══');

  for (final entry in prompts.entries) {
    final pname = entry.key;
    stdout.writeln('━━━━━ $pname ━━━━━');
    final badProbes = <String>[];
    for (final m in _messages.entries) {
      final name = m.key;
      final probe = m.value;
      final sys = entry.value.replaceAll('{msg}', probe.full);
      final dirtySamples = <String>[];
      for (var r = 1; r <= repeats; r++) {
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
          dirtySamples.add('ERROR:$e');
          continue;
        }
        final out = _cleanApp(raw);
        final fails = _check(out, probe.full, probe.minEN, probe.expectEN);
        dump.writeln('\n«$pname|$name r$r»');
        dump.writeln('  IN : ${probe.full}');
        dump.writeln('  OUT: ${out.replaceAll('\n', ' ⏎ ')}');
        dump.writeln('  FAILS: ${fails.isEmpty ? "none ✅" : fails.join(", ")}');
        if (fails.isNotEmpty) dirtySamples.add(fails.join(','));
      }
      final status = dirtySamples.isEmpty
          ? '✅ $repeats/$repeats clean'
          : '❌ ${dirtySamples.length}/$repeats dirty [${dirtySamples.join(' | ')}]';
      stdout.writeln('  «$name» $status');
      if (dirtySamples.isNotEmpty) badProbes.add(name);
      await dump.flush();
    }
    stdout.writeln('  → $pname: ${badProbes.length}/${_messages.length} probes have dirty samples\n');
  }
  await dump.flush();
  await dump.close();
  stdout.writeln('Raw outputs → $outFile');
  stdout.writeln('DONE-QC3');
  await local.stop();
  exit(0);
}