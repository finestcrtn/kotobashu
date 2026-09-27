// The app must REOPEN a session with its context intact.
//
// The bug this pins: a session's messages were PERSISTED and DISPLAYED but never
// SENT. Launching the app showed a blank chat (the id was hard-coded to 'main'
// and the transcript was never even read), and picking a session from the Chats
// list filled the message list while leaving the model's context empty — so the
// LLM started every reply as a brand-new conversation. Worse, booting into a
// non-loaded store meant the first append OVERWROTE the transcript with a
// single turn, destroying the conversation that was in it.
//
// This exercises the real thing (temp dir on disk, real SessionStore, real
// Brain, real request payload) through `openLatestSession` /
// `openSessionInto` — the same functions chat_page calls on launch and on
// session switch.
//
// Why a plain `test` and not `testWidgets`: a widget's OWN real I/O never
// completes inside `testWidgets`' fake-async zone. Verified with a minimal
// probe (a StatefulWidget that reads a file in initState) — it hangs, with no
// exception, until the harness is killed. That is why the open-and-seed logic
// lives in free functions: the app calls them from a widget, the tests call
// them in a real zone, and there is only one implementation.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/session/session_open.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

/// Records every request so a test can assert what the MODEL was given.
class _CapturingClient extends LlmClient {
  _CapturingClient() : super(model: 'm', streaming: false) {
    maxTokens = 64;
  }
  final requests = <List<Map<String, dynamic>>>[];

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    requests.add(messages.map((m) => Map<String, dynamic>.from(m)).toList());
    return 'はい。';
  }
}

void main() {
  late String root;
  late AppStorage storage;

  setUp(() async {
    root = (await Directory.systemTemp.createTemp('kotoba_open_')).path;
    storage = AppStorage(root);
    await storage.init();
  });

  tearDown(() async {
    final d = Directory(root);
    if (d.existsSync()) await d.delete(recursive: true);
  });

  /// Writes a transcript exactly the way SessionStore does.
  Future<void> seed(String id, int updatedAt, List<Map<String, String>> turns) async {
    final store = SessionStore(storage, id);
    for (final t in turns) {
      store.turns.add(StoredTurn(
        role: t['role']!,
        text: t['text']!,
        raw: t['raw'],
        timestamp: DateTime.fromMillisecondsSinceEpoch(updatedAt),
      ));
    }
    await storage.writeJson(storage.sessionTranscript(id), {
      'id': id,
      'updatedAt': updatedAt,
      'turns': store.turns.map((t) => t.toJson()).toList(),
    });
  }

  List<Map<String, String>> turns(int n) => [
        for (var i = 0; i < n; i++) ...[
          {'role': 'user', 'text': 'ユーザー $i'},
          {'role': 'assistant', 'text': '返答 $i', 'raw': '返答 $i'},
        ],
      ];

  Brain newBrain() => Brain(client: _CapturingClient(), systemPrompt: 'SYS')
    ..contextLimit = 100000;

  group('openLatestSession — what a launch does', () {
    test('a first run opens nothing and leaves the brain clean', () async {
      final brain = newBrain();
      expect(await openLatestSession(storage: storage, brain: brain), isNull);
      expect(brain.messages, isEmpty);
    });

    test('opens the MOST RECENT session, not the alphabetically first',
        () async {
      await seed('alpha', 1000, turns(1)); // 2 msgs
      await seed('zulu', 9000, turns(3)); // 6 msgs
      final brain = newBrain();

      final store = await openLatestSession(storage: storage, brain: brain);

      expect(store!.id, 'zulu');
      expect(brain.messages.length, 6);
    });

    test("a reopened session's messages are really sent to the model",
        () async {
      // The user's exact complaint: 4 messages saved, then the app put them on
      // screen while the model was given nothing.
      await seed('main', 5000, turns(2));
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 100000;

      await openLatestSession(storage: storage, brain: brain);
      await brain.send('俺の名前は？');

      final sent = client.requests.single;
      // system + the 4 restored turns + this turn's user message. The reply is
      // not in its own request, so it is absent here by design.
      expect(sent.map((m) => m['role']).toList(),
          ['system', 'user', 'assistant', 'user', 'assistant', 'user']);
      expect(sent[1]['content'], 'ユーザー 0');
      expect(sent[3]['content'], 'ユーザー 1');
      expect(sent.last['content'], '俺の名前は？');
    });

    test('opening a session does not rewrite it', () async {
      // The data-loss half of the bug: booting into an unloaded store meant the
      // next append rewrote the transcript from scratch. Merely opening the app
      // must not modify any transcript.
      await seed('main', 5000, turns(2));
      final path = storage.sessionTranscript('main').path;
      final before = File(path).readAsStringSync();

      await openLatestSession(storage: storage, brain: newBrain());

      expect(File(path).readAsStringSync(), before);
    });

    test('a later launch of the same session does not double the context',
        () async {
      await seed('main', 5000, turns(2));
      final brain = newBrain();

      await openLatestSession(storage: storage, brain: brain);
      expect(brain.messages.length, 4);
      // Launching again replaces rather than appends — a session reopened ten
      // times must not hold ten copies of the conversation.
      await openLatestSession(storage: storage, brain: brain);
      await openLatestSession(storage: storage, brain: brain);

      expect(brain.messages.length, 4);
    });

    test('a transcript left mid-reply keeps the unanswered question', () async {
      // Real shape: the app was closed after the user turn was appended but
      // before the reply landed. Restoring must not silently drop it.
      await seed('main', 5000, [
        {'role': 'user', 'text': 'ねえ'},
        {'role': 'assistant', 'text': 'なに？', 'raw': 'なに？'},
        {'role': 'user', 'text': '聞いてない'},
      ]);
      final brain = newBrain();

      await openLatestSession(storage: storage, brain: brain);

      expect(brain.messages.length, 3);
      expect(brain.messages.last['content'], '聞いてない');
    });

    test('a transcript of only assistant turns restores as no context',
        () async {
      // A roleplay session opened and abandoned: nothing to anchor on.
      await seed('main', 5000, [
        {'role': 'assistant', 'text': '开场白です'},
      ]);
      final brain = newBrain();

      await openLatestSession(storage: storage, brain: brain);

      expect(brain.messages, isEmpty);
    });

    test('the context meter counts what was restored', () async {
      await seed('main', 5000, turns(2));
      final brain = Brain(client: _CapturingClient(), systemPrompt: 'SYS')
        ..contextLimit = 8192;

      await openLatestSession(storage: storage, brain: brain);

      // The meter is what made the bug visible: it read 0 msgs while the
      // transcript showed a full conversation.
      expect(brain.contextUsage.messageCount, 4);
      expect(brain.contextUsage.historyTokens, greaterThan(0));
    });
  });

  group('openSessionInto — what switching chats does', () {
    test('switching swaps the context completely', () async {
      await seed('a', 1000, turns(1)); // 2 msgs
      await seed('b', 2000, turns(2)); // 4 msgs
      final brain = newBrain();

      await openSessionInto(storage: storage, id: 'a', brain: brain);
      expect(brain.messages.length, 2);

      await openSessionInto(storage: storage, id: 'b', brain: brain);
      expect(brain.messages.length, 4);
      expect(brain.messages.first['content'], 'ユーザー 0');

      // …and back again, which is the user's exact reported sequence.
      await openSessionInto(storage: storage, id: 'a', brain: brain);
      expect(brain.messages.length, 2);
    });

    test('the switched-to session is what the next reply is built on',
        () async {
      await seed('a', 1000, [
        {'role': 'user', 'text': '私の名前は花子'},
        {'role': 'assistant', 'text': 'はじめまして花子さん', 'raw': 'はじめまして花子さん'},
      ]);
      await seed('b', 2000, turns(2));
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 100000;

      await openSessionInto(storage: storage, id: 'b', brain: brain);
      await brain.send('名前なに？');

      final sent = client.requests.single;
      // Session b's content only — nothing leaked in from session a.
      expect(sent.any((m) => '${m['content']}'.contains('花子')), isFalse);
      expect(sent[1]['content'], 'ユーザー 0');
    });

    test('opening an unknown session yields an empty context, not a crash',
        () async {
      final brain = newBrain();
      final store =
          await openSessionInto(storage: storage, id: 'nope', brain: brain);

      expect(store.turns, isEmpty);
      expect(brain.messages, isEmpty);
    });

    test('a resumed unanswered turn merges with the next user message',
        () async {
      // The transcript ended on a user turn, so the next message would
      // otherwise produce two user turns in a row.
      await seed('main', 5000, [
        {'role': 'user', 'text': 'ねえ'},
        {'role': 'assistant', 'text': 'なに？', 'raw': 'なに？'},
        {'role': 'user', 'text': 'PARISの旅'},
      ]);
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 100000;
      await openSessionInto(storage: storage, id: 'main', brain: brain);

      await brain.send('ホテルどうだった？');

      final sent = client.requests.single;
      expect(sent.map((m) => m['role']).toList(),
          ['system', 'user', 'assistant', 'user']);
      expect(sent.last['content'], 'PARISの旅\n\nホテルどうだった？');
    });

    test('a new (empty) session starts clean after a loaded one', () async {
      await seed('main', 5000, turns(2));
      final brain = newBrain();
      await openSessionInto(storage: storage, id: 'main', brain: brain);
      expect(brain.messages.length, 4);

      // "New chat" creates a fresh id with no transcript on disk.
      final fresh =
          await openSessionInto(storage: storage, id: 'brand-new', brain: brain);
      expect(fresh.turns, isEmpty);
      expect(brain.messages, isEmpty,
          reason: 'a new chat must not inherit the previous conversation');
    });
  });
}
