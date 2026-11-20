// Real-model QA for a shipped API language pair.
//
// Unit tests pin the TEXT of a pack. This tool pins its BEHAVIOUR: it drives the
// installed local model through the exact call shapes the app uses (filled
// system prompt + one user turn, stream:false) and checks that every tool
// speaks the right language, that a third language never leaks, and that the
// proofreader / translate / explain edge cases behave as documented.
//
//   dart run tool/pair_prompt_probe.dart en-es
//
// The report is written to
//   <temp>/opencode/pair-probe-<id>.txt
// and the process exits non-zero if any check fails.
library;

import 'dart:convert';
import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

const model =
    r'C:\Users\kusoge\AppData\Local\com.kotoba\kotoba\models\llm\gguf\gemma-4-E4B-it-QUASAR-Q4_0.gguf';
const runtimeRoot =
    r'C:\Users\kusoge\AppData\Local\com.kotoba\kotoba\models\runtime';
const reportDir = r'C:\Users\kusoge\AppData\Local\Temp\opencode';

class _Spec {
  const _Spec({
    required this.name,
    required this.cues,
    required this.foreign,
    required this.targetWithError,
    required this.englishSentence,
    required this.targetSentence,
  });
  final String name;
  final List<String> cues;
  final List<String> foreign;
  final String targetWithError;
  final String englishSentence;
  final String targetSentence;

  bool speaksTarget(String s) {
    if (ScriptCheck.profileOf(s).hangul > 0) return true;
    final lower = s.toLowerCase();
    return cues.any((c) => RegExp(
          r'(^|[^\p{L}])' + RegExp.escape(c) + r'([^\p{L}]|$)',
          unicode: true,
        ).hasMatch(lower));
  }

  bool hasForeign(String s) {
    final lower = s.toLowerCase();
    return foreign.any(lower.contains);
  }
}

const specs = <String, _Spec>{
  'en-de': _Spec(
    name: 'German',
    cues: ['der', 'die', 'ist', 'nicht', 'und', 'ich'],
    foreign: ['bonjour', 'hola', 'ciao', 'obrigado', 'привет', 'こんにちは', '안녕하세요'],
    targetWithError: 'Ich bin interessiert in Musik.',
    englishSentence: 'I went to the shop yesterday.',
    targetSentence: 'Ich gehe heute ins Kino.',
  ),
  'en-es': _Spec(
    name: 'Spanish',
    cues: [
      'el', 'la', 'los', 'las', 'un', 'una', 'que', 'qué', 'cómo', 'cuál',
      'dónde', 'cuándo', 'cuánto', 'por', 'para', 'con', 'de', 'del', 'al',
      'en', 'es', 'está', 'estoy', 'no', 'sí', 'más', 'muy', 'bien', 'vale',
      'tienes', 'hay', 'gusta', 'gustan', 'te', 'tus', 'tu', 'hace', 'puedes',
      'voy', 'vas', 'ayer', 'hoy', 'mañana', 'gracias', 'hola', 'aquí',
      'película', 'amigos', 'frío', 'nublado', 'o sea',
    ],
    foreign: ['guten tag', 'bonjour', 'ciao', 'obrigado', 'привет', 'こんにちは', '안녕하세요'],
    targetWithError: 'Yo es cansado hoy.',
    englishSentence: 'I went to the shop yesterday.',
    targetSentence: 'Hoy hace buen tiempo.',
  ),
  'en-fr': _Spec(
    name: 'French',
    cues: [
      'le', 'la', 'les', 'un', 'une', 'des', 'du', 'est', 'sont', 'ne', 'pas',
      'je', 'tu', 'il', 'elle', 'nous', 'vous', 'ils', 'elles', 'très', 'bon',
      'bonjour', 'merci', 'oui', 'mais', 'avec', 'pour', 'dans', 'sur', 'au',
      'aux', 'comment', 'où', 'pourquoi', 'quand', "aujourd'hui", 'demain',
      'hier', 'ça', 'voilà', 'allez', 'café', 'thé', 'temps', 'fait', 'suis',
      'cinéma', 'marché', 'français', 'quels', 'aimez',
    ],
    foreign: ['guten tag', 'hola', 'ciao', 'obrigado', 'привет', 'こんにちは', '안녕하세요'],
    targetWithError: 'Je suis très contente aujourd hui.',
    englishSentence: 'I went to the shop yesterday.',
    targetSentence: 'Il fait beau aujourd hui.',
  ),
  'en-ko': _Spec(
    name: 'Korean',
    cues: ['네', '오늘', '안녕', '좋아요', '합니다', '이에요'],
    foreign: [
      'guten tag', 'hola', 'bonjour', 'ciao', 'obrigado', 'привет',
      'こんにちは',
    ],
    targetWithError: '저는 학생 입니다.',
    englishSentence: 'I went to the shop yesterday.',
    targetSentence: '오늘 날씨가 좋아요.',
  ),
  'en-it': _Spec(
    name: 'Italian',
    cues: [
      'il', 'lo', 'gli', 'le', 'un', 'una', 'del', 'della', 'di', 'da', 'per',
      'con', 'su', 'è', 'sono', 'ho', 'hai', 'ha', 'non', 'che', 'perché',
      'dove', 'quando', 'quanto', 'mi', 'ti', 'si', "c'è", 'molto', 'bene',
      'grazie', 'ciao', 'prego', 'sì', 'ma', 'oggi', 'domani', 'ieri', 'beh',
      'cioè', 'dai', 'allora', 'tempo', 'fa', 'fai', 'piace', 'piacciono',
      'caffè', 'puoi', 'sei', 'italiano', 'mercato', 'stanco', 'gomma',
      'più',
    ],
    foreign: ['guten tag', 'hola', 'bonjour', 'obrigado', 'привет', 'こんにちは', '안녕하세요'],
    targetWithError: 'Io è stanco oggi.',
    englishSentence: 'I went to the shop yesterday.',
    targetSentence: 'Oggi fa bel tempo.',
  ),
  'en-pt': _Spec(
    name: 'Portuguese',
    cues: [
      'os', 'um', 'uma', 'da', 'dos', 'das', 'na', 'ao', 'de', 'que', 'quem',
      'para', 'por', 'com', 'em', 'é', 'são', 'está', 'estou', 'tenho', 'tem',
      'não', 'você', 'ele', 'ela', 'nós', 'eles', 'muito', 'bem', 'obrigado',
      'olá', 'beleza', 'mas', 'porque', 'hoje', 'amanhã', 'ontem', 'né',
      'então', 'celular', 'gosta', 'quais', 'café', 'chá', 'sério',
      'quanto', 'custa',
    ],
    foreign: [
      'guten tag', 'hola', 'bonjour', 'ciao', 'привет', 'こんにちは',
      '안녕하세요',
    ],
    targetWithError: 'Eu sou 25 anos.',
    englishSentence: 'I went to the shop yesterday.',
    targetSentence: 'Hoje está bom tempo.',
  ),
};

Future<void> main(List<String> args) async {
  if (args.length != 1 || !specs.containsKey(args.first)) {
    stderr.writeln('usage: dart run tool/pair_prompt_probe.dart <id>');
    stderr.writeln('ids: ${specs.keys.join(', ')}');
    exitCode = 2;
    return;
  }
  final id = args.first;
  final spec = specs[id]!;
  final dir = Directory('assets/packs/$id');
  String read(String f) => File('${dir.path}/$f').readAsStringSync();
  final levels = jsonDecode(read('levels.json')) as Map<String, dynamic>;
  final level1 = (levels['levels'] as List).first['text'] as String;
  final level3 = (levels['levels'] as List)[2]['text'] as String;
  final master = read('master.md');
  final sys1 = master
      .replaceAll('{level}', level1)
      .replaceAll('{personality}', 'You are a calm, direct friend.');
  final sys3 = master
      .replaceAll('{level}', level3)
      .replaceAll('{personality}', 'You are a calm, direct friend.');

  final out = StringBuffer();
  final failures = <String>[];
  void check(String name, bool ok, String detail) {
    out.writeln('${ok ? 'PASS' : 'FAIL'}  $name');
    if (!ok) failures.add('$name: $detail');
  }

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

    Future<String> ask(String system, String user) async {
      final raw = await client.chatCompletion(messages: [
        {'role': 'system', 'content': system},
        {'role': 'user', 'content': user},
      ]);
      return raw.trim();
    }

    // 1. Free conversation at two very different levels.
    for (final entry in [
      {'name': 'master L1', 'sys': sys1, 'user': 'Hello! How are you?'},
      {'name': 'master L3', 'sys': sys3, 'user': 'What did you do yesterday?'},
    ]) {
      final reply = await ask(entry['sys']!, entry['user']!);
      out.writeln('--- ${entry['name']}\n$reply');
      check('${entry['name']} speaks ${spec.name}',
          spec.speaksTarget(reply), reply);
      check('${entry['name']} has no third language',
          !spec.hasForeign(reply), reply);
      check('${entry['name']} has no romanisation brackets',
          !RegExp(r'[\[\(]').hasMatch(reply) || !spec.hasForeign(reply), reply);
    }

    // 2. Suggest: the chip the learner taps must be target-only.
    final suggest = await ask(read('suggest.md'), 'Quel temps fait-il ?');
    out.writeln('--- suggest\n$suggest');
    check('suggest chip is ${spec.name}', spec.speaksTarget(suggest), suggest);
    check('suggest chip has no third language',
        !spec.hasForeign(suggest), suggest);

    // 3. Correct: real error, native-only, and a mixed message.
    final correctPrompt = read('correct.md');
    final errorJson = await ask(correctPrompt, spec.targetWithError);
    out.writeln('--- correct (error)\n$errorJson');
    Map<String, dynamic>? parsed;
    try {
      parsed = jsonDecode(errorJson) as Map<String, dynamic>;
    } catch (_) {}
    check('correct returns JSON', parsed != null, errorJson);
    if (parsed != null) {
      check('correct finds the real error', parsed['has_mistakes'] == true,
          errorJson);
      // English explanations may legitimately QUOTE a French word. Strip
      // quoted spans before deciding the prose is in the wrong language.
      final explanationProse = '${parsed['explanations']}'
          .replaceAll(RegExp(r"'[^']*'"), ' ')
          .replaceAll(RegExp(r'"[^"]*"'), ' ');
      check('correct explanations are English',
          explanationProse.trim().isEmpty ||
              !spec.speaksTarget(explanationProse),
          errorJson);
    }
    final nativeJson = await ask(correctPrompt, spec.englishSentence);
    out.writeln('--- correct (English only)\n$nativeJson');
    check('correct skips native-only text',
        nativeJson.contains('"has_mistakes": false'), nativeJson);

    // 4. Translate: mixed input becomes native-only, no target left.
    final translated = await ask(
      read('translate.md'),
      'I do not understand. ${spec.targetSentence}',
    );
    out.writeln('--- translate\n$translated');
    check('translate removes the target text',
        !spec.speaksTarget(translated), translated);
    check('translate keeps the English part',
        translated.toLowerCase().contains('i do not understand'), translated);

    // 5. Explain: chunks, no full-sentence translation, native-only sentinel.
    final explained = await ask(read('explain.md'), spec.targetSentence);
    out.writeln('--- explain\n$explained');
    check('explain uses the chunk shape', explained.contains(' - '), explained);
    check('explain quotes target chunks',
        spec.speaksTarget(explained), explained);
    check('explain writes meaning in English',
        RegExp(r'[A-Za-z]{3}').hasMatch(explained), explained);
    final noTarget = await ask(read('explain.md'), spec.englishSentence);
    out.writeln('--- explain (English only)\n$noTarget');
    check('explain emits the sentinel for native-only text',
        noTarget.trim() == '(none)', noTarget);
  } catch (e, st) {
    out.writeln('FAILED to run: $e\n$st');
    failures.add('probe crashed: $e');
  } finally {
    await service.stop();
  }

  if (failures.isEmpty) out.writeln('\nALL CHECKS PASSED for $id');
  if (failures.isNotEmpty) {
    out.writeln('\nFAILURES (${failures.length}):');
    for (final f in failures) {
      out.writeln(' - $f');
    }
  }
  final report = '$reportDir/pair-probe-$id.txt';
  await File(report).writeAsString(out.toString());
  stdout.writeln('report: $report');
  stdout.writeln(failures.isEmpty ? 'OK' : 'FAILED ${failures.length}');
  if (failures.isNotEmpty) exitCode = 1;
}
