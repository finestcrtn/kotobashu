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

  group('neutraliseRoleplaySetup', () {
    test('re-states the seats the other way round, which is the whole point', () {
      // "you are the barber, I am the client" is written BY the learner, so "you"
      // is the app. After the flip the model reads it as its own words, so the
      // note has to say who is who from the model's side of the table.
      final out = neutraliseRoleplaySetup(
          "let's roleplay in english. scene: barber shop. you are the barber, "
          'I am the client. you start now.');
      expect(out, contains('THEY are the barber'));
      expect(out, contains('YOU are the client'));
      expect(out, isNot(contains('Reply ONLY as')),
          reason: 'the directive is the bait and must not survive');
    });

    test('handles the shipped English template, hyphen and contraction', () {
      final out = neutraliseRoleplaySetup(
          "Let's role-play in a restaurant. I'm the waiter, you're the customer.");
      expect(out, contains('THEY are the waiter'));
      expect(out, contains('YOU are the customer'));
    });

    test('keeps Cyrillic role names', () {
      final out = neutraliseRoleplaySetup(
          'let us roleplay in english. scene: парикмахерская. you are the '
          'парикмахер, I am the клиент. you start now.');
      expect(out, contains('THEY are the парикмахер'));
      expect(out, contains('YOU are the клиент'));
    });

    test('when the roles cannot be read, it still says a scene is running', () {
      // Dropping the line entirely was tried and is worse: a barber scene whose
      // setup was dropped produced "I just want to chat and practice English" for
      // "What can I do for you today?", because nothing was left to say a scene
      // was happening.
      final out = neutraliseRoleplaySetup('let us roleplay in english, you start now.');
      expect(out, contains('roleplay scene'));
      expect(out, contains('a character IN it'));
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

    test('the scene survives, and no role instruction is left standing', () {
      final flipped = buildFlippedMessages([
        {'role': 'user', 'content':
            "let's roleplay in english. scene: barber shop. you are the "
            'barber, I am the client. Reply ONLY as the barber — never write a '
            'line for me. you start now.'},
        {'role': 'assistant', 'content': 'Hey there. What can I do for you today?'},
      ]);
      expect(flipped.length, 2,
          reason: 'the setup is kept: it is the only thing that says a scene '
              'is happening, and dropping it costs the suggestion the context');
      expect(flipped.last['content'],
          'Hey there. What can I do for you today?');
      final rewritten = '${flipped.first['content']}';
      expect(rewritten, contains('YOU are the client'));
      expect(rewritten, isNot(contains('never write a line')));
      expect(rewritten, isNot(contains('Reply ONLY as')));
    });

    test('a normal first user message is untouched', () {
      final flipped = buildFlippedMessages([
        {'role': 'user', 'content': 'you are the only one I trust'},
        {'role': 'assistant', 'content': 'hi'},
      ]);
      expect(flipped.first['content'], 'you are the only one I trust');
    });

    test('only the LEARNER\'s lines are rewritten, and that is the point', () {
      // After the flip a `user` message becomes the model's OWN words, which is
      // how "you are the barber" became an instruction it obeyed. An `assistant`
      // message becomes a `user` message, i.e. something said TO it, so a line
      // that merely mentions roleplay is harmless and worth keeping as context.
      final flipped = buildFlippedMessages([
        {'role': 'assistant', 'content': 'sure, let us do a role-play'},
        {'role': 'user', 'content': 'you are the waiter, I am the guest'},
      ]);
      expect(flipped.first['content'], 'sure, let us do a role-play');
      expect('${flipped.last['content']}', contains('YOU are the guest'));
    });
  });
}
