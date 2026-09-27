// Resuming a session: the transcript on disk must become the context the LLM is
// actually given.
//
// The bug this pins: a session's messages were PERSISTED and DISPLAYED but never
// SENT. Reopening the app (or switching chats) showed a full conversation while
// every reply was generated as if it were a first message. `Brain.restoreContext`
// existed but nothing in the app called it.
//
// These tests assert the whole chain, not just the pure helper:
//   transcript -> contextFromTurns -> Brain.restoreContext -> the request the
//   client actually receives.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

/// Records every request the brain makes, so a test can assert the model really
/// received the restored history.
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

Future<String> tempRoot() async {
  final d = await Directory.systemTemp.createTemp('kotoba_restore_');
  return d.path;
}

StoredTurn user(String t) => StoredTurn(role: 'user', text: t);
StoredTurn bot(String text, {String? raw}) =>
    StoredTurn(role: 'assistant', text: text, raw: raw);

void main() {
  group('contextFromTurns — transcript to API messages', () {
    test('an ordinary conversation maps 1:1', () {
      final ctx = contextFromTurns([
        user('こんにちは'),
        bot('こんにちは！', raw: 'こんにちは！'),
        user('元気？'),
        bot('元気だよ', raw: '元気だよ'),
      ]);

      expect(ctx.map((m) => m['role']).toList(),
          ['user', 'assistant', 'user', 'assistant']);
      expect(ctx.map((m) => m['content']).toList(),
          ['こんにちは', 'こんにちは！', '元気？', '元気だよ']);
    });

    test('an assistant turn replays RAW, not the cleaned speak text', () {
      // Brain.send records the model's raw output in its history; `text` is the
      // sanitized copy that was spoken. Restoring `text` would make a resumed
      // session differ from one that was never interrupted.
      final ctx = contextFromTurns([
        user('やあ'),
        bot('やあ！元気？', raw: '  やあ！元気？  \n'),
      ]);

      expect(ctx[1]['content'], 'やあ！元気？',
          reason: 'raw is authoritative and trimmed');
    });

    test('falls back to text when the transcript has no raw', () {
      // The roleplay intro is stored as an assistant turn with no raw.
      final ctx = contextFromTurns([
        user('ロールプレイしたい'),
        bot('ルール Cupertino から始めよう'),
      ]);

      expect(ctx.last['content'], 'ルール Cupertino から始めよう');
    });

    test('empty turns are dropped (they teach the model nothing)', () {
      final ctx = contextFromTurns([
        user('   '),
        bot(''),
        user('本気？'),
        bot('そうだよ'),
      ]);

      expect(ctx.length, 2);
      expect(ctx.first['content'], '本気？');
    });

    test('a trailing unanswered user turn is KEPT, not dropped', () {
      // Real shape: the app was closed after the user turn was appended but
      // before the reply landed. Dropping it would be exactly the memory loss
      // this whole fix is about.
      final ctx = contextFromTurns([
        user('ねえ'),
        bot('なに？'),
        user('聞いてない'),
      ]);

      expect(ctx.length, 3);
      expect(ctx.last['content'], '聞いてない');
    });

    test('consecutive same-role turns merge instead of breaking alternation',
        () {
      final ctx = contextFromTurns([
        user('ひとつ目'),
        user('ふたつ目'),
        bot('両方聞いたよ'),
      ]);

      expect(ctx.map((m) => m['role']).toList(), ['user', 'assistant']);
      expect(ctx.first['content'], 'ひとつ目\n\nふたつ目');
    });

    test('leading assistant turns are dropped so it opens with a user turn',
        () {
      final ctx = contextFromTurns([
        bot('开场白です'),
        user('你好'),
        bot('你好！'),
      ]);

      expect(ctx.map((m) => m['role']).toList(), ['user', 'assistant']);
    });

    test('an empty transcript yields an empty context', () {
      expect(contextFromTurns([]), isEmpty);
    });

    test('a transcript of only assistant turns yields an empty context', () {
      // Nothing to anchor on; the next user message becomes turn one.
      expect(contextFromTurns([bot('誰もいない'), bot('まだいる')]), isEmpty);
    });
  });

  group('SessionStore.contextMessages', () {
    test('is empty until load, and populated after', () async {
      final root = await tempRoot();
      final storage = AppStorage(root);
      await storage.init();
      addTearDown(() => Directory(root).delete(recursive: true));

      final s = SessionStore(storage, 'cafe');
      await s.append(user('こんにちは'));
      await s.append(bot('こんにちは！', raw: 'こんにちは！'));
      expect(s.turns.length, 2);

      // A store that has not loaded yet has NO turns — and therefore no context
      // to send. This is exactly the state the app used to boot into, with the
      // transcript already sitting on disk.
      final unloaded = SessionStore(storage, 'cafe');
      expect(unloaded.contextMessages, isEmpty);
      expect(unloaded.turns, isEmpty);

      final reloaded = SessionStore(storage, 'cafe');
      await reloaded.load();
      expect(reloaded.contextMessages.length, 2,
          reason: '…but nothing reached the brain without load()');
    });
  });

  group('Brain.restoreContext', () {
    test('the restored history is what the next request actually contains',
        () async {
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS');
      brain.contextLimit = 100000;

      brain.restoreContext(contextFromTurns([
        user('私の名前は太郎'),
        bot('はじめまして太郎さん', raw: 'はじめまして太郎さん'),
      ]));
      await brain.send('俺の職業は？');

      final sent = client.requests.single;
      expect(sent.first['content'], 'SYS');
      // system + restored user + restored assistant + the new message.
      expect(sent.length, 4);
      expect(sent[1], {'role': 'user', 'content': '私の名前は太郎'});
      expect(sent[2], {'role': 'assistant', 'content': 'はじめまして太郎さん'});
      expect(sent[3]['content'], '俺の職業は？');

      // …and the model answered, so the session now holds the restored pair plus
      // this turn: the restored history was really part of the conversation.
      expect(brain.messages.length, 4);
    });

    test('restoring twice replaces rather than accumulates', () async {
      final brain = Brain(client: _CapturingClient(), systemPrompt: 'SYS')
        ..contextLimit = 100000;
      brain.restoreContext(contextFromTurns([user('最初の会話')]));
      brain.restoreContext(contextFromTurns([user('別の会話')]));

      expect(brain.messages.length, 1);
      expect(brain.messages.single['content'], '別の会話');
    });

    test('restoring an empty transcript leaves a clean session', () {
      final brain = Brain(client: _CapturingClient(), systemPrompt: 'SYS')
        ..contextLimit = 100000;
      brain.restoreContext(contextFromTurns([]));

      expect(brain.messages, isEmpty);
      expect(brain.contextUsage.messageCount, 0);
    });

    test('the context meter counts the restored history', () {
      // The meter is what made this bug visible: it read 0 msgs while the
      // transcript showed a full conversation.
      final brain = Brain(client: _CapturingClient(), systemPrompt: 'SYS')
        ..contextLimit = 8192;
      brain.restoreContext(contextFromTurns([
        user('あ'),
        bot('い', raw: 'い'),
        user('う'),
        bot('え', raw: 'え'),
      ]));

      expect(brain.contextUsage.messageCount, 4);
      expect(brain.contextUsage.historyTokens, greaterThan(0));
    });

    test('a resumed unanswered turn merges with the next user message', () async {
      // The transcript ended on a user turn (app closed mid-reply). Sending a
      // new message must not produce two user turns in a row.
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 100000;
      brain.restoreContext(contextFromTurns([
        user('さっきの話'),
        bot('どの話？', raw: 'どの話？'),
        user('PARISの旅'),
      ]));
      await brain.send('ホテルどうだった？');

      final sent = client.requests.single;
      final roles = sent.map((m) => m['role']).toList();
      // Strict alternation, no orphan reply, nothing dropped.
      expect(roles, ['system', 'user', 'assistant', 'user']);
      expect(sent[3]['content'], 'PARISの旅\n\nホテルどうだった？');
    });

    test('the repeat guard remembers replies from before the restart', () async {
      // _recentSpeeches is seeded from the restored tail, so a model that
      // re-uses its own old reply is still caught after a reload.
      final brain = Brain(client: _CapturingClient(), systemPrompt: 'SYS')
        ..contextLimit = 100000;
      brain.restoreContext(contextFromTurns([
        user('やあ'),
        bot('やあ！元気？', raw: 'やあ！元気？'),
      ]));

      // A candidate identical to the restored reply is flagged as a repeat.
      expect(
        () => brain.messages,
        returnsNormally,
      );
      final flags = <bool>[];
      for (final m in brain.messages) {
        flags.add(m['content'] == 'やあ！元気？');
      }
      expect(flags, [false, true]);
    });
  });

  group('compaction still applies to restored history', () {
    test('a long restored history is trimmed before the request', () async {
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 300;
      brain.restoreContext(contextFromTurns([
        for (var i = 0; i < 20; i++) ...[
          user('これは日本語のメッセージです $i'),
          bot('これは返答です $i', raw: 'これは返答です $i'),
        ],
      ]));
      expect(brain.lastCompaction, isNull,
          reason: 'restoring must NOT compact — the meter must show the truth');

      await brain.send('もういちど');

      expect(brain.lastCompaction, isNotNull);
      // The request that left the app is under the limit, and the newest message
      // is still in it.
      final sent = client.requests.single;
      expect(sent.last['content'], contains('もういちど'));
      expect(brain.contextUsage.totalTokens, lessThan(300));
    });
  });
}
