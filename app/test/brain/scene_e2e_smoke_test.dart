import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/compaction/scene_reviewer.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/context/cefr.dart';
import 'package:kotoba/src/core/brain/context/reference_library.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';

/// LIVE end-to-end: a scripted roleplay dialog goes through the real model;
/// we watch for `end_of_scene`, then run the SceneReviewer and check the
/// summary differs between a mistake-heavy and a clean scene.
///
/// Run: KOTOBA_LIVE=1 KOTOBA_LOCAL_URL=http://127.0.0.1:PORT/v1
///      flutter test test/brain/scene_e2e_smoke_test.dart
Future<({
  String system,
  LlmClient client,
  ReferenceLibrary lib,
  ReferenceFile scene,
})> setup() async {
  final root = await Directory.systemTemp.createTemp('scene_live_');
  addTearDown(() => root.delete(recursive: true));
  final refs = Directory('${root.path}/references');
  await refs.create(recursive: true);
  final scenarioFile = File('${refs.path}/scenarios/cafe.md');
  await scenarioFile.parent.create(recursive: true);
  await scenarioFile.writeAsString(r'''---
name: cafe_barista
roleplay: true
---
SCENE: you are the café barista; the user is a customer.
BEATS
1. Greet and offer a seat.
2. Take the drink order.
3. Serve and ask if they want anything else.
4. Present the bill and say goodbye.
RULES: advance one beat per turn; if the user goes off-scene, acknowledge in one line and return to the current beat. Set end_of_scene true on the last beat.
''');

  final lib = ReferenceLibrary();
  await lib.discover(refs.path);
  final scene = lib.roleplayFiles.firstWhere((f) => f.name == 'cafe_barista');
  final masterOverride = await File(
    '/home/finestcrtn/.local/share/com.kotoba.kotoba/references/master.md',
  ).readAsString();
  final system = BrainContext.build(
    userInfoMarkdown: '# User profile\n\n- Level: 1\n'
        '- Target language: Japanese',
    masterPromptOverride: masterOverride,
    cefr: cefrBlocks[1],
    availableReferences: lib.availableBlock(),
  );
  final url = Platform.environment['KOTOBA_LOCAL_URL'];
  final client = (url == null || url.isEmpty)
      ? LlmClient(online: true, streaming: true)
      : LlmClient(baseUrl: url, streaming: true);
  return (system: system, client: client, lib: lib, scene: scene);
}

Future<({List<StoredTurn> turns, bool ended})> runScene(
  LlmClient client,
  String system,
  ReferenceLibrary lib,
  ReferenceFile scene,
  List<String> script,
) async {
  final brain = Brain(client: client, systemPrompt: system);
  final turns = <StoredTurn>[];
  var ended = false;

  Future<bool> step(String userText, {bool first = false}) async {
    turns.add(StoredTurn(role: 'user', text: userText));
    final preload = first ? await lib.roleplayBlock(scene) : null;
    final t = await brain.send(userText, preload: preload);
    turns.add(StoredTurn(role: 'assistant', text: t.speakText));
    if (t.endOfScene) return true;
    return false;
  }

  for (var i = 0; i < script.length; i++) {
    if (await step(script[i], first: i == 0)) {
      ended = true;
      break;
    }
  }
  // Give the model a few natural closers if the scene hasn't ended yet.
  const closers = [
    'それでは、ありがとうございました！',
    'よかった、また来ます！',
    'お会計も済んだので、また！',
  ];
  var c = 0;
  while (!ended && c < closers.length) {
    if (await step(closers[c])) ended = true;
    c++;
  }
  return (turns: turns, ended: ended);
}

void _printReport(String tag, SceneReport r) {
  // ignore: avoid_print
  print('>>> [$tag] wrap: ${r.spokenWrap}');
  for (final e in r.errors) {
    // ignore: avoid_print
    print('       ERROR  «${e.said}» -> «${e.shouldSay}»  why: ${e.why}'
        '${e.topic == null ? '' : '  topic: ${e.topic}'}');
  }
  for (final s in r.strengths) {
    // ignore: avoid_print
    print('       STRENGTH  $s');
  }
  // ignore: avoid_print
  print('       next: ${r.nextProposal}   next_scene: ${r.nextScene}');
}

void main() {
  final run = Platform.environment['KOTOBA_LIVE'] == '1';

  test('mistake-heavy cafe scene → end_of_scene + reviewer reports errors',
      () async {
    final s = await setup();
    final res = await runScene(s.client, s.system, s.lib, s.scene, [
      'こんにちは',
      'コーヒーのください', // の → を
      '水はください', // は → を
      'はい、いきますます', // 行きます
      'お会計をしてください',
      'ありがとう',
    ]);

    final report = await SceneReviewer(client: s.client).review(
      sceneName: s.scene.name,
      turns: res.turns,
      availableScenes: [s.scene.name],
    );

    // ignore: avoid_print
    print('>>> MISTAKES scene: ended=${res.ended} turns=${res.turns.length}');
    if (report != null) _printReport('MISTAKES', report);

    expect(res.ended, isTrue,
        reason: 'The scene should reach end_of_scene naturally.');
    expect(report, isNotNull,
        reason: 'SceneReviewer must return a summary after end_of_scene.');
    expect(report!.errors, isNotEmpty,
        reason: 'The mistake-heavy scene should yield errors.');
  },
      skip: run ? false : 'set KOTOBA_LIVE=1 + KOTOBA_LOCAL_URL to run',
      timeout: const Timeout(Duration(minutes: 10)));

  test('clean cafe scene → end_of_scene + reviewer reports few/no errors',
      () async {
    final s = await setup();
    final res = await runScene(s.client, s.system, s.lib, s.scene, [
      'こんにちは',
      'コーヒーをください',
      'アイスでお願いします',
      'それだけです',
      'お会計をお願いします',
      'ありがとうございました',
    ]);

    final report = await SceneReviewer(client: s.client).review(
      sceneName: s.scene.name,
      turns: res.turns,
      availableScenes: [s.scene.name],
    );

    // ignore: avoid_print
    print('>>> CLEAN scene: ended=${res.ended} turns=${res.turns.length}');
    if (report != null) _printReport('CLEAN', report);

    expect(res.ended, isTrue,
        reason: 'The clean scene should also reach end_of_scene.');
    expect(report, isNotNull);
    expect(report!.errors.length, lessThanOrEqualTo(1),
        reason: 'The clean scene should have (almost) no errors.');
  },
      skip: run ? false : 'set KOTOBA_LIVE=1 + KOTOBA_LOCAL_URL to run',
      timeout: const Timeout(Duration(minutes: 10)));
}