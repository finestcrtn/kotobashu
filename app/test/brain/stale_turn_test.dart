// Undo while the model is still generating, and the reply lands afterwards.
//
// Reported: after undoing a message, the next reply was shown twice over -- first
// the answer to the message that had been deleted, then, a moment later, the
// answer to what the user actually sent. And the context box read one message
// higher than the screen.
//
// The log showed the guard firing and being useless:
//
//   UNDO: removing «gocha» and 1 message(s) after it
//   BRAIN-RESTORE: messages=3
//   BRAIN-TURN: #4 «ok»
//   LLM-TIME: total=5030ms
//   UNDO-LATE: a reply arrived for a turn the user had undone; discarded
//
// The discard was real and came too late. `Brain.send` streams the reply to the
// UI through `onSpeak` and writes it into the model's memory with
// `recordReply` -- both inside `send`, before the caller ever saw the result. So
// a caller-side check discarded the value and kept the damage: the stale reply had
// already been shown, and the user's stale message plus that reply were both
// still in the context.
//
// The fix is that the check happens inside `send`, at the last moment before the
// turn becomes visible to anyone, and it rolls the session back to where it was
// before the turn was added. These tests cover the rollback itself.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/brain.dart';
import 'package:kotoba/src/core/brain/chat_session.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';

/// The smallest client that satisfies the session -- it is never called here.
class _UnusedClient extends LlmClient {
  _UnusedClient() : super(baseUrl: 'http://unused');
}

ChatSession _session() =>
    ChatSession(client: _UnusedClient(), systemPrompt: 'teacher');

void main() {
  group('ChatSession.truncateTo, the rollback an abandoned turn uses', () {
    test('removes the user turn AND the reply the turn added', () {
      final s = _session();
      s
        ..addUserMessage('played football')
        ..recordReply('nice');

      // `before` is captured before the user turn is added.
      s.truncateTo(0);
      expect(s.messageCount, 0);
    });

    test('leaves everything before the turn alone', () {
      final s = _session();
      s
        ..addUserMessage('hi')
        ..recordReply('hey')
        ..addUserMessage('played football')
        ..recordReply('nice')
        ..addUserMessage('you?');

      s.truncateTo(2);
      expect(s.messageCount, 2);
      expect('${s.messages.last['content']}', 'hey');
    });

    test('is a no-op when the count is past the end', () {
      final s = _session()..addUserMessage('hi');
      s.truncateTo(99);
      expect(s.messageCount, 1);
    });

    test('a negative count clamps rather than throwing', () {
      final s = _session()..addUserMessage('hi');
      s.truncateTo(-3);
      expect(s.messageCount, 0);
    });
  });

  group('StaleTurnException', () {
    test('is distinguishable from a real failure', () {
      // The caller handles this differently from every other error: the reply is
      // good, it is just for a conversation that no longer exists. Swallowing it
      // into a generic catch is what made the bug invisible.
      const e = StaleTurnException('discarded before publishing');
      expect(e, isA<Exception>());
      expect(e.why, 'discarded before publishing');
      expect(e.toString(), contains('StaleTurnException'));
    });
  });
}
