// End-to-end compaction probe — drives the REAL local model through Brain with a
// deliberately SMALL context window so the trigger fires within a handful of
// turns, and prints exactly what the app did (BRAIN-CTX) and what each request
// actually carried. Nothing here changes app behaviour; it only exercises it.
//
//   dart run tool/compaction_probe.dart [--ctx=1024] [--turns=14]
import 'dart:io';

import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context_budget.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _devModelPath =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

void main(List<String> args) async {
  var ctx = 3072;
  var turns = 12;
  for (final a in args) {
    if (a.startsWith('--ctx=')) ctx = int.parse(a.substring(6));
    if (a.startsWith('--turns=')) turns = int.parse(a.substring(8));
  }

  final local = LocalLlmService();
  final baseUrl = await local.start(
    modelPath: _devModelPath,
    gpuLayers: 99,
    contextSize: ctx, // small, so compaction triggers fast
    threads: 12,
  );
  stdout.writeln('SERVER ctx=$ctx url=$baseUrl\n');

  final client = LlmClient(
    baseUrl: baseUrl,
    model: 'gemma-4-E4B-it-QUASAR-Q4_0',
    streaming: false,
  );
  final brain = Brain(client: client, systemPrompt: masterPrompt)
    ..contextLimit = ctx;

  // Warm the model so the first measured turn isn't paying model load.
  await brain.send('こんにちは。');

  stdout.writeln('turn | session msgs | reply chars');
  stdout.writeln('-----+--------------+-------------');
  var compactions = 0;
  for (var i = 0; i < turns; i++) {
    final before = brain.messages.length;
    final turn = await brain.send(
      '日本語の練習をしています。今日は友達と一緒に映画館へ行きました。'
      '映画はとても面白かったです。そのあとで才可以晩ごはんを食べました。'
      '今日はとても長い一日でした。番号は${i + 1}です。',
    );
    final after = brain.messages.length;
    final report = brain.lastCompaction;
    if (report != null) {
      compactions++;
      stdout.writeln('  >>> COMPACTED: $report');
    }
    stdout.writeln('${(i + 1).toString().padLeft(4)} | '
        '${'$before->$after'.padRight(12)} | ${turn.speakText.length}');
  }

  stdout.writeln('\ncompactions fired: $compactions / $turns turns');
  stdout.writeln('final session messages: ${brain.messages.length}');
  stdout.writeln('default local window constant: ${kLocalContextTokens}');
  stdout.writeln('DONE-COMPACTION-PROBE');
  await local.stop();
  exit(0);
}
