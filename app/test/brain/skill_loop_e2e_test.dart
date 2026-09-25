import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/context/reference_library.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/tools/read_reference.dart';

/// End-to-end verification of the whole skill chain with a STUB provider that
/// behaves like a model which — after seeing `<available-references>` in the
/// prompt — decides to read the skill before replying:
///
///   1. system prompt contains the skill (name + path + trigger sentence);
///   2. the model "calls" read_reference("skills/test_skill.md");
///   3. the tool's content is fed back via role:tool;
///   4. the final reply follows the skill's mandatory format ([SKILL] …).
///
/// Fully deterministic (stub-driven) → runs in CI as the regression gate.
void main() {
  test('skill is in the prompt, gets read, and shapes the reply', () async {
    final root = await Directory.systemTemp.createTemp('kskill_');
    addTearDown(() => root.delete(recursive: true));

    // The nonsense test skill: a trigger word + a mandatory reply marker so a
    // normal answer can never be confused with a skill-used answer.
    final skill =
        '---\n'
        'name: test_skill\n'
        'description: MANDATORY. When the user says "zebra" you must read this '
        'file and ALWAYS start your reply with [SKILL].\n'
        '---\n'
        'Always start your reply with "[SKILL] " and mention "quantum cucumber".\n';
    final skillFile = File('${root.path}/skills/test_skill.md');
    await skillFile.parent.create(recursive: true);
    await skillFile.writeAsString(skill);

    // 1) Discovery + prompt assembly (the boot path, minus chat_page State).
    final library = ReferenceLibrary();
    await library.discover(root.path);
    final systemPrompt = BrainContext.build(
      userInfoMarkdown: '# User profile\n- Level: 1',
      modelId: 'stub',
      availableReferences: library.availableBlock(),
    );

    // 2) Stub provider: request 1 → read_reference tool call; request 2+ → reply.
    final bodies = <String>[];
    var requestCount = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final raw =
          await request.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      bodies.add(utf8.decode(raw));
      request.response.statusCode = 200;
      request.response.headers.contentType =
          ContentType('text', 'event-stream', charset: 'utf-8');
      requestCount++;
      if (requestCount == 1) {
        // The model decides to read the skill file.
        final args = jsonEncode({'file': 'skills/test_skill.md'});
        request.response.write('data: ${jsonEncode({
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c1',
                    'function': {'name': 'read_reference', 'arguments': args},
                  },
                ],
              },
            },
          ],
        })}\n\n');
      } else {
        // The model now answers per the skill it just read.
        request.response.write('data: ${jsonEncode({
          'choices': [
            {'delta': {'content': '[SKILL] quantum cucumber'}},
          ],
        })}\n\n');
      }
      request.response.write('data: [DONE]\n\n');
      await request.response.close();
    });

    final brain = Brain(
      client: LlmClient(baseUrl: 'http://127.0.0.1:${server.port}'),
      systemPrompt: systemPrompt,
      tools: [ReadReferenceTool(root.path)],
    );

    final turn = await brain.send('zebra zebra zebra');

    // 2) Skill was listed in the system prompt with name, path, trigger.
    expect(bodies, hasLength(2));
    final firstSystem = jsonDecode(bodies.first)['messages'][0]['content'] as String;
    expect(firstSystem, contains('<available-references>'));
    expect(firstSystem, contains('test_skill (skills/test_skill.md)'));
    expect(firstSystem, contains('MANDATORY. When the user says "zebra"'));

    // 3) The read happened: the follow-up request carried the tool result with
    //    the actual skill content.
    final secondBody =
        jsonDecode(bodies[1])['messages'] as List<dynamic>;
    final toolContents = secondBody
        .where((m) => m['role'] == 'tool')
        .map((m) => m['content'] as String)
        .join('\n');
    expect(toolContents, contains('Always start your reply with'));
    expect(toolContents, contains('quantum cucumber'));

    // 4) The reply follows the skill's mandatory marker — not a normal answer.
    expect(turn.speakText, '[SKILL] quantum cucumber');

    // 5) History stays clean (no injected reference block, no tool artifacts
    //    leaking into the persisted view beyond the valid sequence).
    expect(brain.messages.first, {'role': 'user', 'content': 'zebra zebra zebra'});
    expect(brain.messages.last['role'], 'assistant');
    expect(brain.messages.last['content'], '[SKILL] quantum cucumber');
  });

  test(
      'trigger preload delivers the skill content without a read call '
      '(the reliable local path)', () async {
    final root = await Directory.systemTemp.createTemp('kskill_pre_');
    addTearDown(() => root.delete(recursive: true));

    // The skill declares a trigger keyword → the app preloads it into the
    // request, so even a model that never calls tools still sees the body.
    final skill =
        '---\n'
        'name: test_skill\n'
        'description: use when the user says zebra, reply [SKILL].\n'
        'triggers: ["zebra"]\n'
        '---\n'
        'Always start your reply with "[SKILL] " and mention "quantum cucumber".\n';
    final skillFile = File('${root.path}/skills/test_skill.md');
    await skillFile.parent.create(recursive: true);
    await skillFile.writeAsString(skill);

    final library = ReferenceLibrary();
    await library.discover(root.path);
    final systemPrompt = BrainContext.build(
      userInfoMarkdown: '# User profile\n- Level: 1',
      modelId: 'stub',
      availableReferences: library.availableBlock(),
    );
    final preload = await library.preloadFor('zebra zebra zebra');
    expect(preload, contains('quantum cucumber'));

    // Stub replies straight away — no tool call at all (like the local model).
    final bodies = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final raw = await request.fold<List<int>>(<int>[], (a, c) => a..addAll(c));
      bodies.add(utf8.decode(raw));
      request.response.statusCode = 200;
      request.response.headers.contentType =
          ContentType('text', 'event-stream', charset: 'utf-8');
      request.response.write('data: ${jsonEncode({
        'choices': [
          {'delta': {'content': '[SKILL] quantum cucumber'}},
        ],
      })}\n\n');
      request.response.write('data: [DONE]\n\n');
      await request.response.close();
    });

    final brain = Brain(
      client: LlmClient(baseUrl: 'http://127.0.0.1:${server.port}'),
      systemPrompt: systemPrompt,
      tools: [ReadReferenceTool(root.path)],
    );
    final turn = await brain.send('zebra zebra zebra', preload: preload);

    // The request carried the skill body via the trigger preload block.
    final userContent = jsonDecode(bodies.first)['messages'].last['content'] as String;
    expect(userContent, contains('<triggered-reference file="skills/test_skill.md">'));
    expect(userContent, contains('quantum cucumber'));
    // And the model used it, despite never calling the tool.
    expect(turn.speakText, '[SKILL] quantum cucumber');
    // History stays clean.
    expect(brain.messages.first, {'role': 'user', 'content': 'zebra zebra zebra'});
  });
}