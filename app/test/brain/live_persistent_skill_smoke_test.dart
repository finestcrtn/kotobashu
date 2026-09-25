import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/context/reference_library.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';

/// LIVE verification of persistent skills (`mode: persistent`) — manual:
/// `KOTOBA_LIVE=1`, point at a local server with `KOTOBA_LOCAL_URL` or use
/// online big-pickle.
///
/// Each persistent rule body mandates a signature (like `[SKILL]`) so an
/// unapplied rule can never pass. Persistent rules are injected into the system
/// prompt right after the master prompt — no keyword, no trigger, no read.
void main() {
  final run = Platform.environment['KOTOBA_LIVE'] == '1';
  final localUrl = Platform.environment['KOTOBA_LOCAL_URL'];

  Future<({String system, LlmClient client})> setup(
      String name, String body) async {
    final root = await Directory.systemTemp.createTemp('kpersist_');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/references/$name.md');
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '---\nname: $name\nmode: persistent\n---\n$body',
    );
    final library = ReferenceLibrary();
    await library.discover(root.path);
    final system = BrainContext.build(
      userInfoMarkdown: '# User profile\n- Level: 1',
      persistentRules: library.persistentBlocks(),
    );
    final client = (localUrl == null || localUrl.isEmpty)
        ? LlmClient(online: true, streaming: true)
        : LlmClient(baseUrl: localUrl, streaming: true);
    return (system: system, client: client);
  }

  Future<String> runUntil(String system, LlmClient client, String msg,
      bool Function(String) ok) async {
    const attempts = 3;
    String? last;
    for (var i = 0; i < attempts; i++) {
      final brain = Brain(client: client, systemPrompt: system);
      last = (await brain.send(msg)).speakText;
      if (ok(last)) break;
    }
    return last!;
  }

  test(
    'live: angry persistent skill colors replies (signature "Hmph.")',
    () async {
      final s = await setup(
        'angry',
        'You MUST start every reply with exactly "Hmph. " and keep the rest '
            'short and annoyed.',
      );
      final last =
          await runUntil(s.system, s.client, 'こんにちは', (r) => r.startsWith('Hmph.'));
      expect(last, startsWith('Hmph.'),
          reason: 'Persistent rule not applied. Got: «$last». Check that '
              'mode: persistent was injected into the system prompt.');
    },
    skip: run ? false : 'set KOTOBA_LIVE=1 to run the live persistent smoke test',
    timeout: const Timeout(Duration(minutes: 6)),
  );

  test(
    'live: teasing persistent skill colors replies (signature "Heyy!")',
    () async {
      final s = await setup(
        'teasing',
        'You MUST start every reply with exactly "Heyy! " and be playful and '
            'flirty but never pushy.',
      );
      final last =
          await runUntil(s.system, s.client, '元気？', (r) => r.startsWith('Heyy!'));
      expect(last, startsWith('Heyy!'),
          reason: 'Persistent rule not applied. Got: «$last». Check that '
              'mode: persistent was injected into the system prompt.');
    },
    skip: run ? false : 'set KOTOBA_LIVE=1 to run the live persistent smoke test',
    timeout: const Timeout(Duration(minutes: 6)),
  );

  test(
    'live: always-two-examples persistent rule (signature "(Ex1)/(Ex2)")',
    () async {
      final s = await setup(
        'always_two_examples',
        'After your reply, always give exactly two short example sentences, '
            'labeled "(Ex1) " and "(Ex2) ".',
      );
      final last = await runUntil(s.system, s.client, 'どう言うの？',
          (r) => r.contains('(Ex1)') && r.contains('(Ex2)'));
      expect(last, allOf(contains('(Ex1)'), contains('(Ex2)')),
          reason: 'Persistent rule not applied. Got: «$last». Check that '
              'mode: persistent was injected into the system prompt.');
    },
    skip: run ? false : 'set KOTOBA_LIVE=1 to run the live persistent smoke test',
    timeout: const Timeout(Duration(minutes: 6)),
  );
}