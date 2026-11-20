// ChatSession is the small, live history object behind Brain. The old
// send/sendStream/sendStep/recordToolTurn API was removed with the tool loop;
// these tests pin the methods that actually exist and are used today.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/chat_session.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';

class _Client extends LlmClient {
  _Client() : super(baseUrl: 'http://fake');
}

ChatSession _session() => ChatSession(client: _Client(), systemPrompt: 'SYS');

void main() {
  group('ChatSession history', () {
    test('records alternating roles and reports the count', () {
      final s = _session();
      expect(s.messageCount, 0);
      s.addUserMessage('hello');
      s.recordReply('hi there');
      expect(s.messageCount, 2);
      expect(s.messages.first['role'], 'user');
      expect(s.messages.last['content'], 'hi there');
    });

    test('two consecutive user turns are merged, not left adjacent', () {
      final s = _session();
      s.addUserMessage('first');
      s.addUserMessage('second');
      expect(s.messageCount, 1);
      expect(s.messages.single['content'], contains('first'));
      expect(s.messages.single['content'], contains('second'));
    });

    test('truncateTo keeps exactly the leading N messages', () {
      final s = _session();
      s.addUserMessage('a');
      s.recordReply('b');
      s.addUserMessage('c');
      s.truncateTo(2);
      expect(s.messageCount, 2);
      expect(s.messages.last['content'], 'b');
      // Out-of-range values are harmless.
      s.truncateTo(99);
      expect(s.messageCount, 2);
    });

    test('loadContext replaces the history and reset clears it', () {
      final s = _session();
      s.addUserMessage('old');
      s.loadContext([
        {'role': 'assistant', 'content': 'restored'},
      ]);
      expect(s.messages.single['content'], 'restored');
      s.reset();
      expect(s.messageCount, 0);
    });
  });

  group('compactIfNeeded', () {
    test('does nothing when the history fits', () {
      final s = _session();
      s.addUserMessage('short');
      final report = s.compactIfNeeded(limit: 100000, fixedTokens: 0);
      expect(report, isNull);
      expect(s.lastCompaction, isNull);
      expect(s.messageCount, 1);
    });

    test('drops the older half when over the limit', () {
      final s = _session();
      // Long ASCII lines give a predictable token estimate (~4 chars/token).
      for (var i = 0; i < 8; i++) {
        s.addUserMessage('turn $i ${'x' * 400}');
        s.recordReply('reply $i ${'y' * 400}');
      }
      final before = s.messageCount;
      final report = s.compactIfNeeded(limit: 500, fixedTokens: 0);
      expect(report, isNotNull);
      expect(report!.compacted, isTrue);
      expect(s.messageCount, lessThan(before));
      expect(s.messages.isNotEmpty, isTrue);
      // The cut leaves a user turn first, as chat templates require.
      expect(s.messages.first['role'], 'user');
    });
  });
}
