// TextTutor prompts are universal: languages are pasted through {native}/{target}
// slots like the "how to say that" tool, so every pair (old or custom) works
// without writing a new prompt. The chunk enters ONLY the first message.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_prompts.dart';

void main() {
  test('every prompt fills its language slots with human names', () {
    for (final template in [
      textTutorPrompt,
      textTutorTranslatePrompt,
      textTutorExplainPrompt,
    ]) {
      final filled = fillTextTutorPrompt(
        template,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
      );
      expect(filled, contains('English'));
      expect(filled, contains('Japanese'));
      expect(filled, isNot(contains('{native}')));
      expect(filled, isNot(contains('{target}')));
      expect(filled, isNot(contains('{script_rules}')));
      expect(filled, isNot(contains('{example}')));
      expect(filled, isNot(contains('{grammar_guide}')));
    }
  });

  test('initial message carries the chunk and native-language reminder', () {
    final initial = fillTextTutorPrompt(
      textTutorInitialMessage,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      chunk: '私は学生です。',
      msg: 'What does は do?',
    );
    expect(initial, contains('私は学生です。'));
    expect(initial, contains('What does は do?'));
    expect(initial, contains('Answer in English.'));
    expect(initial, isNot(contains('{chunk}')));
    expect(initial, isNot(contains('{msg}')));

    final follow = fillTextTutorPrompt(
      textTutorFollowUpMessage,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      msg: 'And です?',
    );
    expect(follow, 'And です?');
    expect(follow, isNot(contains('私は学生です。')));
  });

  test(
    'Japanese rules and explain example are injected ONLY for target ja',
    () {
      for (final template in [
        textTutorPrompt,
        textTutorTranslatePrompt,
        textTutorExplainPrompt,
      ]) {
        final ja = fillTextTutorPrompt(
          template,
          nativeLanguage: 'English',
          targetLanguage: 'Japanese',
          targetCode: 'ja',
          chunk: '私は学生です。',
          msg: 'question',
        );
        expect(ja, contains('No romaji.'));
        expect(ja, contains('No readings in ( ) or [ ].'));
        expect(ja, isNot(contains('{script_rules}')));

        final es = fillTextTutorPrompt(
          template,
          nativeLanguage: 'German',
          targetLanguage: 'Spanish',
          targetCode: 'es',
          chunk: 'Hola.',
          msg: 'question',
        );
        expect(es, isNot(contains('No romaji')));
        expect(es, isNot(contains('romaji')));
        expect(es, isNot(contains('今日はいい天気ですね')));
        expect(es, isNot(contains('{script_rules}')));
      }
    },
  );

  test(
    'the explain example is present only in the Japanese explain prompt',
    () {
      final ja = fillTextTutorPrompt(
        textTutorExplainPrompt,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
        targetCode: 'ja',
        msg: 'コソコソして隠したがったって',
      );
      expect(ja, contains('今日はいい天気ですね'));
      expect(ja, contains('One line per block'));
      expect(ja, contains('Never write labels like PIECE'));

      final es = fillTextTutorPrompt(
        textTutorExplainPrompt,
        nativeLanguage: 'German',
        targetLanguage: 'Spanish',
        targetCode: 'es',
        msg: 'Hola',
      );
      expect(es, isNot(contains('今日はいい天気ですね')));
      expect(es, contains('One line per block'));
    },
  );

  test('romaji bracket annotations right after Japanese are stripped', () {
    const leaked =
        '変えて (kaete) means to change. '
        '切り開いていけ (kirihiraite ike) is an imperative. '
        'This English aside (I think) stays.';
    final out = stripJapaneseRomajiAnnotations(leaked);
    expect(out, isNot(contains('(kaete)')));
    expect(out, isNot(contains('kirihiraite')));
    expect(out, contains('変えて means to change.'));
    expect(out, contains('切り開いていけ is an imperative.'));
    expect(out, contains('This English aside (I think) stays.'));
  });

  test('curly braces are stripped from user-facing model text', () {
    const leaked =
        '{私} - I; pronoun\n{らしさ} - quality\nMy own unique style is what it is.';
    final cleaned = cleanTextTutorOutput(leaked, japanese: true);
    expect(cleaned, isNot(contains('{')));
    expect(cleaned, isNot(contains('}')));
    expect(cleaned, contains('私 - I; pronoun'));
    expect(cleaned, contains('らしさ - quality'));
  });

  test('tutor prompt enforces the native language and example format', () {
    final prompt = fillTextTutorPrompt(
      textTutorPrompt,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      targetCode: 'ja',
    );
    expect(prompt, contains('You MUST write your answer in English'));
    expect(prompt, contains('Never write explanation sentences in Japanese'));
    expect(prompt, contains('give 2-3 short natural Japanese sentences'));
    expect(prompt, contains('put each example on its own line'));
  });

  test('prompts stay compact for small models', () {
    for (final template in [textTutorPrompt, textTutorExplainPrompt]) {
      final ja = fillTextTutorPrompt(
        template,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
        targetCode: 'ja',
        msg: 'x',
      );
      expect(
        ja.length,
        lessThan(1200),
        reason: 'long prompts hurt small-model adherence',
      );
    }
  });

  test('prompts work for any pair without per-pair files', () {
    final filled = fillTextTutorPrompt(
      textTutorTranslatePrompt,
      nativeLanguage: 'German',
      targetLanguage: 'Spanish',
      targetCode: 'es',
      msg: 'Hola mundo',
    );
    expect(filled, contains('Spanish'));
    expect(filled, contains('German'));
    expect(filled, contains('Hola mundo'));
    expect(filled, isNot(contains('romaji')));
  });

  test('user text containing braces is inserted verbatim', () {
    final filled = fillTextTutorPrompt(
      textTutorInitialMessage,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      chunk: 'chunk',
      msg: 'literal {chunk} braces',
    );
    // msg is replaced last, so its own braces stay untouched.
    expect(filled, contains('literal {chunk} braces'));
  });
}
