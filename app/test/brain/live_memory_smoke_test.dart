import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';
import 'package:kotoba/src/core/brain/tools/update_learning_progress.dart';

/// NATURAL memory-write verification (the "does it record it" test).
///
/// Sends a message that SHOULD make the model want to record learning progress
/// through the REAL provider + tool, then asserts the write landed in
/// `references/user.md` on disk.
///
/// Not part of CI: run manually with `KOTOBA_LIVE=1` (uses the online
/// big-pickle tier, needs network). Stochastic by nature — if it flakes, tune
/// the message/prompt, don't disable the harness.
void main() {
  final run = Platform.environment['KOTOBA_LIVE'] == '1';
  test(
    'live: a memory-worthy message produces a real memory write',
    () async {
      final root = await Directory.systemTemp.createTemp('kotoba_live_');
      addTearDown(() => root.delete(recursive: true));
      final refs = Directory('${root.path}/references');
      await refs.create(recursive: true);
      final profile = UserProfileFile('${refs.path}/user.md');
      await profile.persist(UserProfileFile.defaultTemplate);

      final brain = Brain(
        client: LlmClient(online: true, streaming: true),
        tools: [UpdateLearningProgressTool(profile)],
      );

      // A message that should clearly warrant recording a durable mistake.
      final reply = await brain.send('日本で毎回「の」と「を」いつも間違えます。');
      expect(reply.speakText.trim(), isNotEmpty);

      final onDisk = await File('${refs.path}/user.md').readAsString();
      final hasMistake = onDisk.contains('を') || onDisk.contains('の');
      final hasTopics = onDisk.contains('topics') || onDisk.contains('mistakes');
      expect(hasMistake || hasTopics, isTrue,
          reason: 'Expected a memory write to record the mistake. '
              'Got user.md:\n$onDisk\n\nReply: ${reply.speakText}');
    },
    skip: run ? false : 'set KOTOBA_LIVE=1 to run the live memory smoke test',
  );
}