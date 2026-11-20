// Random topics: the third way to start a chat.
//
// The behaviour that makes it work is one line in the app — the question is
// recorded in the brain's history as an ASSISTANT turn, so the model believes it
// asked. Everything after that is an ordinary turn. These tests cover the parts
// that can be reached without a model: the pool itself, and the restore rule
// that has to keep the opener from being thrown away as a dangling reply.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/brain/topic/topic.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

class _CapturingClient extends LlmClient {
  _CapturingClient({this.replies}) : super(model: 'm', streaming: false) {
    maxTokens = 64;
  }
  final List<String>? replies;
  final requests = <List<Map<String, dynamic>>>[];
  int _n = 0;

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
    final i = _n++;
    final script = replies;
    // Distinct replies per call unless a script is given: a constant reply trips
    // the repeat guard, which is correct but makes assertions about the wrong
    // thing.
    return script == null ? 'Reply $i' : script[i.clamp(0, script.length - 1)];
  }
}

/// Always returns the same index, so picks are reproducible. `Random` is an
/// interface class in dart:math, so it is implemented, not extended.
class _First implements Random {
  @override
  int nextInt(int max) => 0;
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0;
}

void main() {
  group('the topic pool', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('kotoba_topics_');
    });

    tearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    test('seeds itself on first run, like the scenario pool', () async {
      expect(File('${dir.path}/topics.jsonl').existsSync(), isFalse);

      final pool = await loadTopics(dir.path);

      expect(pool, isNotEmpty);
      expect(File('${dir.path}/topics.jsonl').existsSync(), isTrue);
    });

    test(
      'the seed is valid: every line parses and has both languages',
      () async {
        final pool = await loadTopics(dir.path);
        expect(pool.length, greaterThan(20));
        for (final t in pool) {
          expect(
            t.question.trim(),
            isNotEmpty,
            reason: '${t.topic} has no question',
          );
          expect(
            (t.target).trim(),
            isNotEmpty,
            reason: '${t.topic} has no Japanese — the bubble shows both',
          );
        }
      },
    );

    test('the message is the question then the Japanese', () async {
      final t = const RpTopic(
        topic: 'movies',
        question: 'What movies do you like?',
        japanese: 'どんな映画が好きですか',
      );
      expect(t.message, 'What movies do you like? どんな映画が好きですか');
    });

    test('a user-edited file wins over the seed', () async {
      await loadTopics(dir.path); // seed
      await File('${dir.path}/topics.jsonl').writeAsString(
        '{"topic":"only","question":"How are you?","japanese":"元気ですか"}\n',
      );

      final pool = await loadTopics(dir.path);
      expect(pool.length, 1);
      expect(pool.single.question, 'How are you?');
    });

    test('malformed lines are skipped, valid ones survive', () async {
      await File('${dir.path}/topics.jsonl').writeAsString(
        [
          '{"topic":"a","question":"One?","japanese":"いち?"}',
          'not json at all',
          '{"topic":"broken"}', // no question
          '{"topic":"b","question":"Two?","japanese":"に?"}',
        ].join('\n'),
      );

      final pool = await loadTopics(dir.path);
      expect(pool.map((t) => t.topic), ['a', 'b']);
    });

    test('a missing question makes the line unusable', () {
      expect(RpTopic.tryParse({'topic': 'x'}), isNull);
      expect(RpTopic.tryParse({'question': '   '}), isNull);
      expect(RpTopic.tryParse('nope'), isNull);
    });

    test('a line without a topic label still works', () {
      final t = RpTopic.tryParse({'question': 'Ready?', 'japanese': 'いい？'});
      expect(t, isNotNull);
      expect(t!.topic, 'Ready?', reason: 'falls back to the question');
    });

    test('missing japanese is allowed (English-only openers still work)', () {
      final t = RpTopic.tryParse({'question': 'Ready?'});
      expect(t, isNotNull);
      expect(t!.message, 'Ready?');
    });

    test('pickRandom returns a member of the pool', () {
      final pool = [const RpTopic(topic: 'a', question: 'A?', japanese: 'あ')];
      expect(pickRandomTopic(pool, _First()).topic, 'a');
    });

    test('an unwritable topics path yields an empty pool, not a crash', () async {
      // A directory where loadTopics expects a FILE makes writeAsString fail on
      // every platform. The old '/proc/...' path was writable on Windows, so
      // the seed succeeded and the test asserted the wrong thing.
      final tmp = await Directory.systemTemp.createTemp('kotoba_topics_bad_');
      addTearDown(() => tmp.delete(recursive: true));
      await Directory('${tmp.path}/topics.jsonl').create();
      final pool = await loadTopics(tmp.path);
      expect(pool, isEmpty);
    });
  });

  group('the opener survives a reload', () {
    test('a leading app-authored assistant turn is KEPT', () {
      // This is the whole point: the model has to believe it asked the question,
      // or a reloaded session would be "user: I like horror" with no question.
      final ctx = contextFromTurns([
        StoredTurn(
          role: 'assistant',
          text: 'What movies do you like? どんな映画が好きですか',
          mode: kAppOpenerTurn,
        ),
        StoredTurn(role: 'user', text: 'I like horror movies'),
      ]);

      expect(ctx.length, 2);
      expect(ctx.first['role'], 'assistant');
      expect(ctx.last['content'], 'I like horror movies');
    });

    test('an UNTAGGED leading assistant turn is still dropped', () {
      // The rule that protects small models from orphan replies must not be
      // weakened: a dangling reply left by a compaction cut still goes.
      final ctx = contextFromTurns([
        StoredTurn(role: 'assistant', text: 'a dangling reply'),
        StoredTurn(role: 'user', text: 'hi'),
      ]);

      expect(ctx.length, 1);
      expect(ctx.single['content'], 'hi');
    });

    test('a tagged opener in the middle is unaffected', () {
      final ctx = contextFromTurns([
        StoredTurn(role: 'user', text: 'hi'),
        StoredTurn(role: 'assistant', text: 'Q?', mode: kAppOpenerTurn),
        StoredTurn(role: 'user', text: 'A'),
      ]);
      expect(ctx.length, 3);
    });

    test('a user turn is never treated as an opener', () {
      final ctx = contextFromTurns([
        StoredTurn(role: 'user', text: 'first', mode: kAppOpenerTurn),
        StoredTurn(role: 'assistant', text: 'reply'),
      ]);
      expect(ctx.first['content'], 'first');
    });
  });

  group('the opener reaches the model as an assistant turn', () {
    test('it sits in the history before the user answers', () async {
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 100000;

      brain.recordAppAssistantTurn('What movies do you like? どんな映画が好きですか');
      await brain.send('I like horror movies');

      final sent = client.requests.single;
      expect(sent.map((m) => m['role']).toList(), [
        'system',
        'assistant',
        'user',
      ]);
      expect(
        sent[1]['content'],
        'What movies do you like? どんな映画が好きですか',
        reason: 'the model must believe it asked this',
      );
      expect(sent[2]['content'], 'I like horror movies');
    });

    test('the round trip is an ordinary turn afterwards', () async {
      final client = _CapturingClient();
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 100000;

      brain.recordAppAssistantTurn('How was your day?');
      await brain.send('Busy.');
      await brain.send('But good.');

      // opener + 2 user turns + 2 replies
      expect(brain.messages.length, 5);
      expect(client.requests.last.map((m) => m['role']).toList(), [
        'system',
        'assistant',
        'user',
        'assistant',
        'user',
      ]);
    });

    test('the opener is dropped by a reset, like everything else', () {
      final brain = Brain(client: _CapturingClient(), systemPrompt: 'SYS')
        ..contextLimit = 100000;
      brain.recordAppAssistantTurn('How was your day?');
      expect(brain.messages.length, 1);

      brain.reset();
      expect(brain.messages, isEmpty);
    });

    test('it seeds the repeat guard, so the model cannot just repeat it', () async {
      // The opener is an assistant turn, so it belongs in the guard's memory of
      // "things I already said". Observable through the guard: a model that
      // echoes the question back is treated as repeating itself and the brain
      // asks again.
      final client = _CapturingClient(replies: ['How was your day?', 'Busy!']);
      final brain = Brain(client: client, systemPrompt: 'SYS')
        ..contextLimit = 100000;

      brain.recordAppAssistantTurn('How was your day?');
      await brain.send('ok');

      expect(
        client.requests.length,
        2,
        reason: 'the first answer was a repeat, so it was regenerated',
      );
      expect(brain.messages.last['content'], 'Busy!');
    });
  });

  group('on disk', () {
    late Directory dir;
    late AppStorage storage;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('kotoba_topic_store_');
      storage = AppStorage(dir.path);
      await storage.init();
    });

    tearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    test('the opener round-trips through the transcript', () async {
      final s = SessionStore(storage, 'main');
      await s.append(
        StoredTurn(
          role: 'assistant',
          text: 'What movies do you like?',
          mode: kAppOpenerTurn,
        ),
      );
      await s.append(StoredTurn(role: 'user', text: 'I like horror movies'));

      final json = await storage.readJson(storage.sessionTranscript('main'));
      final turns = (json!['turns'] as List).cast<Map<String, dynamic>>();
      expect(turns.first['mode'], 'topic');

      final back = SessionStore(storage, 'main');
      await back.load();
      expect(back.contextMessages.first['role'], 'assistant');
      expect(back.contextMessages.last['content'], 'I like horror movies');
    });

    test('a session with only the opener restores it', () async {
      final s = SessionStore(storage, 'main');
      await s.append(
        StoredTurn(
          role: 'assistant',
          text: 'How was your day?',
          mode: kAppOpenerTurn,
        ),
      );

      final back = SessionStore(storage, 'main');
      await back.load();
      expect(
        back.contextMessages.single['content'],
        'How was your day?',
        reason: 'the user has not answered yet — the question must survive',
      );
    });
  });
}
