// The suggested reply came back as another waiter line.
//
// The app plays a waiter, says "Welcome to the restaurant. What can I get for
// you?", and the suggested reply was "What would you like to order tonight?" —
// the app's own role again, not something the customer would say.
//
// The flip is mechanically correct and stays that way. The bug is in what the
// flip does to a roleplay setup: the setup is the LEARNER's message, and the
// flip turns it into an assistant message, so "you are the waiter, I am the
// guest" arrives at the suggestion model as its own instruction and it obeys.
//
// These tests pin the detection that stops that, against the app's real
// templates rather than text invented for the test. Both of those were got wrong
// by eye first:
//   * the English intro is hyphenated AND contracted — "Let's role-PLAY ... I'M
//     the waiter, YOU'RE the guest" — so searching for "let's roleplay" misses
//     it on the hyphen and "you are the" misses it on the contraction;
//   * the Russian pack's intro is entirely in Russian, which no English-only
//     pattern will ever match, and the learner reads the intro in their own
//     language.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/suggest_reply.dart';

void main() {
  group('isRoleplaySetup: the app\'s own templates', () {
    test('the English intro template, verbatim from language_pack.dart', () {
      expect(
        isRoleplaySetup("Let's role-play in a restaurant. I'm the waiter, "
            "you're the customer. Does that work, or would you rather choose "
            'a different setting?'),
        isTrue,
        reason: 'hyphen in "role-play" and the contractions in "I\'m"/"you\'re" '
            'both hide the role assignment',
      );
    });

    test('the Russian pack intro, verbatim from roleplay.json', () {
      expect(
        isRoleplaySetup('Давай разыграем сценку «ресторан». Я — официант, '
            'ты — гость. Нравится, или хочешь другую тему?'),
        isTrue,
        reason: 'the learner reads the intro in their own language, so a '
            'detector that only knows English leaves Russian roleplays broken',
      );
    });

    test('the Russian pack initiator, verbatim from roleplay.json', () {
      expect(
        isRoleplaySetup("let's roleplay in english. scene: ресторан. you are "
            'the официант, I am the гость. гость садится за столик\n'
            'Reply ONLY as the официант — never write a line for me, never '
            'quote me, no speaker names, no colons. Keep it 1-2 short natural '
            'spoken eng\nyou start now.'),
        isTrue,
      );
    });
  });

  group('isRoleplaySetup: how people actually type it', () {
    test('plain english, several spellings', () {
      for (final s in [
        "let's roleplay in english",
        'lets roleplay in english',
        'lets role play in english',
        "Let's do a role-play, you be the barista",
        'you start now',
        'Reply ONLY as the interviewer',
        'never write a line for me',
      ]) {
        expect(isRoleplaySetup(s), isTrue, reason: 'should match: "$s"');
      }
    });

    test('russian, several spellings', () {
      for (final s in [
        'давай ролевая игра',
        'Давай разыграем сценку',
        'давай сценку в ресторане',
        'ты будешь официантом',
        'я буду гостем',
      ]) {
        expect(isRoleplaySetup(s), isTrue, reason: 'should match: "$s"');
      }
    });

    test('a role assignment spelled out in one message', () {
      expect(isRoleplaySetup('you are the waiter, I am the customer'), isTrue);
    });
  });

  group('isRoleplaySetup: must NOT eat ordinary conversation', () {
    // Every one of these is something a learner says in a normal chat, and
    // dropping it from the suggestion's context would quietly make the chips
    // worse. "you are the" on its own was the trap: it is ordinary English.
    test('"you are the" without the matching "i am the" is not a setup', () {
      for (final s in [
        'you are the only one who gets me',
        'you are the best teacher ever',
        'i am the one who cooked it',
        'you are so funny',
      ]) {
        expect(isRoleplaySetup(s), isFalse, reason: 'should NOT match: "$s"');
      }
    });

    test('ordinary chat stays untouched', () {
      for (final s in [
        'hi',
        "how's your day going",
        'I love horror movies',
        'what does that word mean?',
        'tell me about the restaurant scene in that film',
        'давай поговорим о ресторане',
        'ты был в ресторане?',
      ]) {
        expect(isRoleplaySetup(s), isFalse, reason: 'should NOT match: "$s"');
      }
    });
  });

  group('buildFlippedMessages', () {
    test('still swaps every role and preserves order', () {
      final flipped = buildFlippedMessages([
        {'role': 'user', 'content': 'hello'},
        {'role': 'assistant', 'content': 'hi there'},
      ]);
      expect(flipped, [
        {'role': 'assistant', 'content': 'hello'},
        {'role': 'user', 'content': 'hi there'},
      ]);
    });

    test('drops the setup, so no role instruction survives the flip', () {
      final flipped = buildFlippedMessages([
        {'role': 'user', 'content':
            "let's roleplay in english. you are the waiter, I am the guest. "
            'you start now.'},
        {'role': 'assistant', 'content':
            'Welcome to the restaurant. What can I get for you?'},
      ]);
      // The decisive assertion: nothing that assigns a role is left standing in
      // a position the model will read as its own instruction.
      expect(flipped.length, 1);
      expect(flipped.single['role'], 'user');
      expect(flipped.single['content'],
          'Welcome to the restaurant. What can I get for you?');
    });

    test('keeps a normal first user message', () {
      final flipped = buildFlippedMessages([
        {'role': 'user', 'content': 'you are the only one I trust'},
        {'role': 'assistant', 'content': 'hi'},
      ]);
      expect(flipped.length, 2);
    });

    test('a roleplay setup mid-history is dropped too, not just at the start',
        () {
      final flipped = buildFlippedMessages([
        {'role': 'user', 'content': 'hey'},
        {'role': 'user', 'content': 'you are the barista, I am the customer'},
        {'role': 'assistant', 'content': 'What can I get for you?'},
      ]);
      expect(flipped.map((m) => m['content']).toList(),
          ['hey', 'What can I get for you?']);
    });

    test('only the LEARNER\'s lines are dropped, and that is the point', () {
      // After the flip a `user` message becomes the model's OWN words, which is
      // how "you are the waiter" became an instruction it obeyed. An `assistant`
      // message becomes a `user` message, i.e. something said TO it -- so a line
      // that merely mentions roleplay is harmless and worth keeping as context.
      // Filtering both would throw away real conversation for no gain.
      final flipped = buildFlippedMessages([
        {'role': 'assistant', 'content': 'sure, let us do a role-play'},
        {'role': 'user', 'content': 'you are the waiter, I am the guest'},
      ]);
      expect(flipped.map((m) => m['content']).toList(),
          ['sure, let us do a role-play']);
      expect(flipped.single['role'], 'user',
          reason: 'it arrived as the other person saying it, not as the model');
    });
  });
}
