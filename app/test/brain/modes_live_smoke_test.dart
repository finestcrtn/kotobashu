import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/mode.dart';
import 'package:kotoba/src/core/brain/prompts/modes.dart';
import 'package:kotoba/src/core/brain/prompts/prompts.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';

/// Gated live smoke (KOTOBA_LIVE=1): boots the LOCAL model, then drives one
/// turn in EACH mode (free / learn / roleplay) against the real brain with the
/// same assembled system prompt shape the app uses, asserting every mode
/// produces clean wire output.
void main() {
  test('three-mode live smoke (free / learn / roleplay)', () async {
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
        online: false,
        baseUrl: baseUrl,
        model: 'local',
        streaming: true,
      );

      String promptFor(ChatMode mode) => BrainContext.build(
          userInfoMarkdown: '# User profile\n- Target language: Japanese\n'
              '- Native language: English\n- Level: 1',
          masterPromptOverride: masterPrompt,
          modeBlock:
              '<mode:${mode.wire}>\n${_seed(mode)}\n</mode:${mode.wire}>',
          cefr: 'Keep sentences short and simple.',
          availableReferences: '',
        );

      Future<String> run(ChatMode mode, String message,
          {String? preload}) async {
        final brain = Brain(client: client, systemPrompt: promptFor(mode));
        final turn = await brain.send(message, preload: preload);
        return turn.speakText;
      }

      final freeText =
          await run(ChatMode.free, '今日はとてもいい天気ですね。何かアドバイスがありますか？');
      expect(freeText.trim(), isNotEmpty);
      expect(freeText, isNot(contains('<')));

      final learnText =
          await run(ChatMode.learn, '「そと」と「そとで」はどう違いますか？教えてください。');
      expect(learnText.trim(), isNotEmpty);
      expect(learnText, isNot(contains('<')));

      final roleplayText = await run(
        ChatMode.roleplay,
        'こんにちは、いらっしゃいませ！',
        preload: '<roleplay>\ncafe_barista\n'
            'You are a café barista. BEATS: greet, offer the menu, take the '
            'order, serve, say goodbye.\n</roleplay>',
      );
      expect(roleplayText.trim(), isNotEmpty);
      expect(roleplayText, isNot(contains('<')));
      // ignore: avoid_print
      print('MODES-LIVE free/learn/roleplay all produced speech.');
    } finally {
      await svc.stop();
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

String _seed(ChatMode m) => switch (m) {
      ChatMode.free => modeFreeBlock,
      ChatMode.roleplay => modeRoleplayBlock,
      ChatMode.learn => modeLearnBlock,
    };