// Decode prompts are universal: languages are pasted through {native}/{target}
// slots like the "how to say that" tool, so every pair (old or custom) works
// without writing a new prompt. The chunk enters ONLY the first message.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/decode/decode_prompts.dart';

void main() {
  test('every prompt fills its language slots with human names', () {
    for (final template in [
      decodeTutorPrompt,
      decodeTranslatePrompt,
      decodeExplainPrompt,
    ]) {
      final filled = fillDecodePrompt(
        template,
        nativeLanguage: 'English',
        targetLanguage: 'Japanese',
      );
      expect(filled, contains('English'));
      expect(filled, contains('Japanese'));
      expect(filled, isNot(contains('{native}')));
      expect(filled, isNot(contains('{target}')));
    }
  });

  test('initial message carries the chunk; follow-up does not', () {
    final initial = fillDecodePrompt(
      decodeInitialMessage,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      chunk: '私は学生です。',
      msg: 'What does は do?',
    );
    expect(initial, contains('私は学生です。'));
    expect(initial, contains('What does は do?'));
    expect(initial, isNot(contains('{chunk}')));
    expect(initial, isNot(contains('{msg}')));

    final follow = fillDecodePrompt(
      decodeFollowUpMessage,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      msg: 'And です?',
    );
    expect(follow, 'And です?');
    expect(follow, isNot(contains('私は学生です。')));
  });

  test('prompts work for any pair without per-pair files', () {
    final filled = fillDecodePrompt(
      decodeTranslatePrompt,
      nativeLanguage: 'German',
      targetLanguage: 'Spanish',
      msg: 'Hola mundo',
    );
    expect(filled, contains('Spanish'));
    expect(filled, contains('German'));
    expect(filled, contains('Hola mundo'));
  });

  test('user text containing braces is inserted verbatim', () {
    final filled = fillDecodePrompt(
      decodeInitialMessage,
      nativeLanguage: 'English',
      targetLanguage: 'Japanese',
      chunk: 'chunk',
      msg: 'literal {chunk} braces',
    );
    // msg is replaced last, so its own braces stay untouched.
    expect(filled, contains('literal {chunk} braces'));
  });
}
