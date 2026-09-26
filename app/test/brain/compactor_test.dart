import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/compaction/compactor.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/brain/output/reply_parser.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/token_estimate.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

class FakeClient extends LlmClient {
  FakeClient() : super(baseUrl: 'http://fake');
  List<List<Map<String, dynamic>>> calls = [];
  String reply = '## Objective\n- learn cafe phrases';

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    calls.add(messages);
    return reply;
  }

  @override
  Stream<String> chatCompletionStream({
    required List<Map<String, dynamic>> messages,
    String? modelOverride,
  }) async* {
    calls.add(messages);
    for (final l in reply.split(' ')) {
      yield l;
    }
  }
}

Future<String> tempRoot() async {
  final d = await Directory.systemTemp.createTemp('kotoba_compact_');
  return d.path;
}

Future<SessionStore> bigSession(AppStorage storage, {int turns = 400}) async {
  final s = SessionStore(storage, 'long');
  await s.append(
    StoredTurn(role: 'user', text: 'はじめましょう'),
  );
  await s.append(
    StoredTurn(
      role: 'assistant',
      text: 'こんにちは！',
      meta: const ReplyMeta(notes: ['hello']),
    ),
  );
  for (var i = 0; i < turns; i++) {
    await s.append(StoredTurn(role: 'user', text: 'question $i'));
await s.append(
        StoredTurn(
          role: 'assistant',
          text: 'answer $i - '.padRight(30, 'あ'),
          meta: ReplyMeta(notes: ['note $i']),
        ),
      );
  }
  return s;
}

void main() {
  late String root;
  late AppStorage storage;

  setUp(() async {
    root = await tempRoot();
    storage = AppStorage(root);
    await storage.init();
  });

  tearDown(() async {
    await Directory(root).delete(recursive: true);
  });

  group('Compactor.compactSession', () {
    test('summarizes the head and keeps a recent tail in context file',
        () async {
      final client = FakeClient();
      client.reply = '## Objective\n- continued';
      final s = await bigSession(storage);
      final before = s.tokenSize;

      expect(before, greaterThan(CompactionLimits.sessionKeepTokens));

      final compactor = Compactor(client: client);
      final summary = await compactor.compactSession(s);

      expect(client.calls, hasLength(1));
      final prompt = client.calls.single.single['content']!;
      expect(prompt, contains('<conversation>'));
      expect(prompt, contains('[User]:'));
      expect(prompt, contains('[Assistant]:'));
      expect(prompt, contains('## Objective'));

      expect(summary, '## Objective\n- continued');

      final ctx = await storage.readJson(storage.sessionContextFile('long'));
      expect(ctx, isNotNull);
      expect(ctx!['summaries'], ['## Objective\n- continued']);
      final recent = ctx['recentTurns'] as List;
      expect(recent, isNotEmpty);
      // recent stays under the (token) keep budget (+ small rounding slack)
      expect(
        estimateTokens(jsonEncode(recent)),
        lessThanOrEqualTo(CompactionLimits.sessionKeepTokens + 100),
      );
    });

    test('asMessages restores via a single conversation-checkpoint user turn',
        () async {
      final ctx = SessionContext(
        summaries: const ['## Objective\n- topic: cafes'],
        recentTurns: const [
          {'role': 'user', 'text': 'what would you say at a cafe?'},
          {'role': 'assistant', 'text': '「コーヒーをください」です。'},
        ],
      );

      final messages = ctx.asMessages();

      expect(messages, hasLength(1));
      expect(messages.single['role'], 'user');
      final content = messages.single['content'] as String;
      expect(content, startsWith('<conversation-checkpoint>'));
      expect(content, contains('<summary>'));
      expect(content, contains('## Objective\n- topic: cafes'));
      expect(content, contains('<recent-context>'));
      expect(content, contains('[User]:'));
      expect(content, contains('what would you say at a cafe?'));
      expect(content, endsWith('</conversation-checkpoint>'));
    });

    test('second compaction feeds the prior summary back in', () async {
      final client = FakeClient();
      client.reply = '## Objective\n- updated';
      final s = await bigSession(storage);
      final compactor = Compactor(client: client);
      await compactor.compactSession(s);
      await compactor.compactSession(s);

      final lastPrompt = client.calls.last.single['content']!;
      expect(lastPrompt, contains('<prior-summary>'));
      expect(lastPrompt, contains('## Objective\n- updated'));
    });

    test('returns null when there is nothing old to compact', () async {
      final client = FakeClient();
      final s = SessionStore(storage, 'short');
      await s.append(StoredTurn(role: 'user', text: 'hi'));
      await s.append(
        StoredTurn(role: 'assistant', text: 'こんにちは'),
      );

      final result = await Compactor(client: client).compactSession(s);
      expect(result, isNull);
      expect(client.calls, isEmpty);
    });
  });

  group('Compactor.compactUserFile', () {
    test('rewrites the profile markdown and re-adds the auto header', () async {
      final client = FakeClient()
        ..reply = '# User profile\n\n- Level: 2\n\n'
            '## Learning history (auto)\n- topics: cafe';
      final refs = Directory('${storage.path}/references');
      await refs.create(recursive: true);
      final profile = UserProfileFile(
          '${storage.path}/references/user.md');
      await profile.persist(
        '# User profile\n\n- Level: 2\n\n## Learning history (auto)\n'
        '- topics: cafe\n- topics: travel\n- mistakes: の vs を\n'.padRight(6000, 'x'),
      );

      await Compactor(client: client).compactUserFile(profile);

      expect(profile.content, contains('# User profile'));
      expect(profile.content, contains('## Learning history (auto)'));
      expect(profile.content.length, lessThan(1000));
    });

    test('persists the ai rewrite and stays inside the cap', () async {
      final client = FakeClient()
        ..reply = '# User profile\n\n- Level: 1\n\n'
            '## Learning history (auto)\n- topics: kept';
      final refs = Directory('${storage.path}/references');
      await refs.create(recursive: true);
      final profile = UserProfileFile(
          '${storage.path}/references/user.md');
      await profile.persist(
        '# User profile\n\n- Level: 1\n\n## Learning history (auto)\n'
        '${List.generate(50, (i) => '- topics: t$i').join('\n')}',
      );

      await Compactor(client: client).compactUserFile(profile);

      expect(profile.content, contains('- topics: kept'));
      expect(profile.content.length,
          lessThanOrEqualTo(UserProfileFile.capChars));
    });
  });
}