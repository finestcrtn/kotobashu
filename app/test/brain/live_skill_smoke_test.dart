import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/context/reference_library.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/tools/read_reference.dart';

/// LIVE skill verification (manual — `KOTOBA_LIVE=1`): the real provider gets a
/// message with the skill's trigger word and MUST reply using the skill's
/// mandatory marker `[SKILL]`, proving the whole chain worked with a real model:
/// discovery → `<available-references>` in the prompt → the model decided to
/// read via read_reference → the reply followed the skill.
///
/// Default provider: online (`big-pickle`). To test the LOCAL model instead,
/// point at a running llama-server with `KOTOBA_LOCAL_URL=http://127.0.0.1:PORT/v1`
/// (start it via the app's LocalLlmService and copy the URL).
///
/// Stochastic by nature (a model may miss the trigger); up to [attempts]
/// retries, then the test fails with guidance. Watch the console log for the
/// `REF-INDEX -> LLM-REQ -> BRAIN-TOOL -> TOOL-READ -> LLM-RES` trail.
void main() {
  final run = Platform.environment['KOTOBA_LIVE'] == '1';
  test(
    'live: a trigger word makes the model read the skill and reply per it',
    () async {
      const attempts = 3;
      final root = await Directory.systemTemp.createTemp('kskill_live_');
      addTearDown(() => root.delete(recursive: true));
      final skillFile = File('${root.path}/skills/test_skill.md');
      await skillFile.parent.create(recursive: true);
      await skillFile.writeAsString(
        '---\n'
        'name: test_skill\n'
        'description: MANDATORY. When the user says "zebra" you must use this '
        'skill and ALWAYS start your reply with [SKILL].\n'
        'triggers: ["zebra"]\n'
        '---\n'
        'Always start your reply with "[SKILL] " and mention "quantum cucumber".\n',
      );

      final library = ReferenceLibrary();
      await library.discover(root.path);
      // Optional A/B: point KOTOBA_MASTER at a file containing an alternate
      // master prompt; otherwise the built-in const is used.
      final masterPath = Platform.environment['KOTOBA_MASTER'];
      final masterOverride = (masterPath != null && masterPath.isNotEmpty)
          ? await File(masterPath).readAsString()
          : null;
      final systemPrompt = BrainContext.build(
        userInfoMarkdown: '# User profile\n- Level: 1',
        modelId: 'live (${Platform.environment['KOTOBA_LOCAL_URL'] ?? 'online'})',
        availableReferences: library.availableBlock(),
        masterPromptOverride: masterOverride,
      );

      final localUrl = Platform.environment['KOTOBA_LOCAL_URL'];
      final client = (localUrl == null || localUrl.isEmpty)
          ? LlmClient(online: true, streaming: true)
          : LlmClient(baseUrl: localUrl, streaming: true);

      final preload = await library.preloadFor('zebra zebra zebra');
      expect(preload, contains('quantum cucumber'),
          reason: 'trigger preload must pull the skill body');

      String? lastReply;
      for (var i = 0; i < attempts; i++) {
        final brain = Brain(
          client: client,
          systemPrompt: systemPrompt,
          tools: [ReadReferenceTool(root.path)],
        );
        final turn = await brain.send('zebra zebra zebra', preload: preload);
        lastReply = turn.speakText;
        if (lastReply.startsWith('[SKILL]') &&
            lastReply.contains('quantum cucumber')) {
          break;
        }
      }

      expect(
        lastReply,
        allOf(startsWith('[SKILL]'), contains('quantum cucumber')),
        reason: 'Expected the skill\'s marker AND the read file\'s contents. '
            'Got: «$lastReply». If it has [SKILL] but no cucumber, the model '
            'did not actually use the skill body — check the console '
            '(REF-PRELOAD -> LLM-REQ shows <triggered-reference> with the file).',
      );
    },
    skip: run ? false : 'set KOTOBA_LIVE=1 to run the live skill smoke test',
    timeout: const Timeout(Duration(minutes: 6)),
  );
}