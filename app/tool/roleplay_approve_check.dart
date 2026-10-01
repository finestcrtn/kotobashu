// Reproduces the user's exact session against the REAL local model, because the
// approval bug was a disagreement between three pieces of logic and only the
// combination shows it:
//
//   1. the hidden approval classifier said YES
//   2. the deterministic suggestion-signal guard said "suggestion"
//   3. so the suggest extractor ran, returned valid JSON whose values were the
//      literal string "undefined", and the roleplay began with
//      `scene: undefined`
//
// The model then did the only sensible thing with it and asked what to talk
// about. Every unit test in the repo passed while this happened, because the
// three pieces are each tested alone.
//
//   dart run tool/roleplay_approve_check.dart
import 'dart:io';

import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_mode.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

const _model =
    '/home/finestcrtn/.local/share/kotoba-models/gemma-4-E4B-it-QUASAR-Q4_0.gguf';

/// What the user types to agree, per pair. This is the exact string that broke:
/// the ru one is the shipped approve chip.
const _approvals = {
  'ru-en': 'Да, давай!',
  'eng-jp': "Yes, let's start!",
};

/// A bare topic pick, which must STILL take the suggest path — the guard exists
/// for this and a fix that just inverts the rule would lose it.
const _topicPicks = {'ru-en': 'кафе', 'eng-jp': 'cafe'};

Future<PackContent> load(String refs, String packId) async {
  final store = PackStore(refs);
  final pack = LanguagePack.byId(packId)!;
  for (final f in LanguagePack.files) {
    final src = File('${pack.assetsDir ?? 'assets/${pack.id}'}/${f.name}');
    if (!await src.exists()) continue;
    final out = File('${store.dirFor(packId)}/${f.name}');
    await out.parent.create(recursive: true);
    await out.writeAsString(await src.readAsString());
  }
  if (pack.id == 'eng-jp') await store.ensure(pack, levelSeed: null);
  final c = PackContent(store, pack);
  await c.load();
  return c;
}

Future<void> main() async {
  final tmp = await Directory.systemTemp.createTemp('approve_check');
  final svc = LocalLlmService();
  final baseUrl = await svc.start(
    modelPath: _model,
    contextSize: 4096,
    threads: Platform.numberOfProcessors > 4
        ? Platform.numberOfProcessors - 2
        : Platform.numberOfProcessors,
  );
  stdout.writeln('model: gemma-4-E4B-it-QUASAR-Q4_0   $baseUrl\n');
  final client = LlmClient(
    baseUrl: baseUrl,
    model: _model.split('/').last.replaceAll('.gguf', ''),
    streaming: false,
  );

  var failures = 0;
  for (final packId in ['ru-en', 'eng-jp']) {
    final content = await load(tmp.path, packId);
    final pack = LanguagePack.byId(packId)!;

    for (final (label, text) in [
      ('APPROVE', _approvals[packId]!),
      ('TOPIC', _topicPicks[packId]!),
    ]) {
      final controller = RoleplayModeController(
        tools: RoleplayTools(client, content: content),
        scenarios: () async => loadScenarios('${tmp.path}/$packId'),
        content: content,
      );
      await controller.startRoleplay();
      final picked = controller.pending;
      final wantSuggested = label == 'TOPIC';
      final choice = await controller.handleReply(text);

      final initiator = choice.initiator;
      // No placeholder, and every slot substituted.
      final substituted = !initiator.contains('undefined') &&
          !initiator.contains('null') &&
          !RegExp(r'\{[a-z_]+\}').hasMatch(initiator);

      // The two cases assert DIFFERENT things, and conflating them is what made
      // this harness report two false failures:
      //   APPROVE -> the initiator must name the scenario that was PICKED, since
      //               that is the one the user agreed to;
      //   TOPIC   -> the user named their own scene, so the initiator must NOT
      //               name the picked one — that is the whole point of the
      //               suggest path.
      final namesPicked = initiator.contains(picked!.setting);
      final ok = substituted &&
          (wantSuggested ? !namesPicked : namesPicked) &&
          choice.usedSuggested == wantSuggested;

      stdout.writeln('${'─' * 68}');
      stdout.writeln('$packId / $label — user typed: «$text»');
      stdout.writeln('  picked        : ${picked?.setting}');
      stdout.writeln('  usedSuggested : ${choice.usedSuggested}'
          ' (expected $wantSuggested)');
      stdout.writeln('  initiator     : ${initiator.split('\n').first}');
      if (!substituted) {
        stdout.writeln('  !! a placeholder or unsubstituted slot reached the model');
      }
      if (wantSuggested && namesPicked) {
        stdout.writeln('  !! the suggest path re-used the picked scenario');
      }
      if (!wantSuggested && !namesPicked) {
        stdout.writeln('  !! approval lost the scenario the user agreed to');
      }
      stdout.writeln('  -> ${ok ? 'PASS' : 'FAIL'}');
      if (!ok) failures++;
    }
  }

  stdout.writeln('${'═' * 68}');
  stdout.writeln(failures == 0
      ? 'PASS — approval keeps the scenario in both packs, and a bare topic '
          'pick still re-routes.'
      : 'FAIL — $failures case(s) wrong.');

  await svc.stop();
  await tmp.delete(recursive: true);
  exit(failures == 0 ? 0 : 1);
}