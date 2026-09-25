import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/prompts/modes.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

/// Gated live probe (KOTOBA_LIVE=1) for the roleplay PROPOSAL→APPROVAL flow:
///   1. roleplay entry → the model must PROPOSE a scenario (set proposed_scene)
///      and ASK, not start;
///   2. approval → with the cafe starter preload, it opens from beat 1 with
///      CUSTOMER-side suggested replies (never the employee line).
void main() {
  test('roleplay propose→approve flow + customer-side chips', () async {
    if (Platform.environment['KOTOBA_LIVE'] != '1') {
      markTestSkipped('KOTOBA_LIVE != 1');
      return;
    }
    const devModel =
        '/home/finestcrtn/.local/share/kotoba-models/LFM2.5-2.6B-QAD-Q4_0.gguf';
    if (!File(devModel).existsSync()) {
      markTestSkipped('dev model missing');
      return;
    }
    final svc = LocalLlmService();
    String baseUrl;
    try {
      baseUrl = await svc.start(modelPath: devModel, contextSize: 16384);
    } catch (e) {
      markTestSkipped('llama-server failed to start: $e');
      return;
    }
    try {
      final client = LlmClient(
          online: false, baseUrl: baseUrl, model: 'local', streaming: true);
      final prompt = BrainContext.build(
        userInfoMarkdown: '# User profile\n- Target language: Japanese\n'
            '- Native language: English\n- Level: 1',
        masterPromptOverride: masterPrompt,
        modeBlock: '<mode:roleplay>\n$modeRoleplayBlock\n</mode:roleplay>',
        cefr: 'Keep sentences short.',
        availableReferences:
            '<available-references>\n- cafe_barista (scenarios/cafe_barista.md): you are a café barista, the user is a customer.\n- shopping_clothes (scenarios/shopping_clothes.md): you are a shop assistant, the user is choosing clothes.\n- ask_directions (scenarios/ask_directions.md): you are a friendly local, the user is lost.\n</available-references>',
      );
      final brain = Brain(client: client, systemPrompt: prompt);

      // 1) Entry: MUST propose, not start.
      final proposed = await brain.send('ロールプレイを始めよう！');
      // ignore: avoid_print
      print('PROPOSED SPEECH: ${proposed.speakText}');
      // ignore: avoid_print
      print('PROPOSED SCENE: ${proposed.proposedScene}  chips=${proposed.suggestedReplies}');
      expect(proposed.speakText.trim(), isNotEmpty);
      expect(proposed.speakText, isNot(contains('<')));

      // 2) Approval → open the cafe scene from beat 1 with customer chips.
      final starter = '<roleplay name="cafe_barista">\n'
          'You are a café barista; the user is a customer. '
          'BEATS: greet, offer the menu, take the order, serve, goodbye.\n'
          '</roleplay>\n'
          '<instruction>This scene is JUST STARTING. In character, open it from '
          'the FIRST beat: introduce the setting in your first line, then invite '
          'the user to begin. Stay in this scene.</instruction>';
      final open = await brain.send('うん、いいよ。', preload: starter);
      // ignore: avoid_print
      print('OPEN SPEECH: ${open.speakText}');
      // ignore: avoid_print
      print('OPEN CHIPS: ${open.suggestedReplies}');
      expect(open.speakText.trim(), isNotEmpty);
      expect(open.speakText, isNot(contains('<')));

      // Chips must be CUSTOMER lines, never the employee's question.
      for (final chip in open.suggestedReplies) {
        expect(chip, isNot(contains('何にしますか')));
        expect(chip, isNot(contains('どこへ行きたい')));
      }

      // 3) NAMED entry: "let's roleplay cafe" → the app opens it directly
      // (starter preload) — the model must START immediately, no proposal/ask.
      final named = await brain.send(
        'ロールプレイしよう、カフェで',
        preload: starter,
      );
      // ignore: avoid_print
      print('NAMED SPEECH: ${named.speakText}');
      // ignore: avoid_print
      print('NAMED CHIPS: ${named.suggestedReplies}');
      expect(named.speakText.trim(), isNotEmpty);
      expect(named.speakText, isNot(contains('<')));
      // Started, not proposing: no "which / do you agree" phrasing, and no
      // asking for approval to pick a scenario.
      expect(named.speakText.contains('どこへ行きたい'), isFalse);
      for (final chip in named.suggestedReplies) {
        expect(chip, isNot(contains('何にしますか')));
      }
    } finally {
      await svc.stop();
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}