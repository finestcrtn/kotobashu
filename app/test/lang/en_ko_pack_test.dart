// The seventh shipped pair: English native, learning Korean. API lookup, no
// dictionary. Hangul is a unique target script, so the script gate does the
// language detection that the Latin-script pairs do with cue words.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

import 'api_pair_checks.dart';

const _src = 'assets/packs/en-ko';

void main() {
  checkApiPair(const ApiPairSpec(
    id: 'en-ko',
    pack: LanguagePack.enKo,
    targetName: 'Korean',
    targetLower: 'ko',
    warmupProbe: '안녕하세요.',
    // Hangul is detected by script, so the cue list is only a fallback.
    targetCues: ['안녕', '네', '오늘', '감사'],
    foreignTokens: [
      'guten tag', 'hola', 'bonjour', 'ciao', 'obrigado', 'привет',
      'こんにちは',
    ],
    seedWords: [
      '은', '는', '이', '가', '을', '를', '의', '에', '안', '못', '네',
      '안녕하세요', '감사합니다', '오늘',
    ],
    approvalTargetWords: ['네', '응', '좋아', '그래', '가자'],
    suggestionTargetPhrases: [
      '어떻게', '대신', '다른', '그보다', '바꾸자',
    ],
    firstTopicQuestion: 'What movies do you like?',
    firstTopicTarget: '어떤 영화를 좋아하세요?',
    translateTargetExample: '안녕하세요, 어떻게 지내세요?',
    explainChunk: '이해하지 못해요',
    correctWrong: '저는 학생 입니다.',
    correctRight: '저는 학생입니다.',
    hangul: true,
  ));

  group('en-ko: Korean-specific content', () {
    String read(String f) => File('$_src/$f').readAsStringSync();

    test('the language codes and endonym are right', () {
      expect(LanguagePack.enKo.title, 'English → 한국어');
      expect(LanguagePair.nameOf('ko'), 'Korean');
      expect(LanguagePair.scriptFamily['ko'], 'hangul');
      expect(LanguagePair.parseId('en-ko'), (native: 'en', target: 'ko'));
    });

    test('the quality section pins the real Korean traps', () {
      final m = read('master.md');
      for (final phrase in [
        'topic particle',
        'past tense endings',
        'romanisation',
        '학생입니다',
      ]) {
        expect(m, contains(phrase), reason: phrase);
      }
    });

    test('every topic target is Hangul and every question is Latin-only', () {
      final topics = (read('topics.jsonl')
              .trim()
              .split('\n')
              .where((l) => l.trim().isNotEmpty)
              .map(jsonDecode)
              .toList())
          .cast<Map<String, dynamic>>();
      for (final t in topics) {
        final target = '${t['target']}';
        final question = '${t['question']}';
        expect(ScriptCheck.profileOf(target).hangul, greaterThan(0),
            reason: target);
        expect(ScriptCheck.profileOf(target).latin, 0, reason: target);
        expect(ScriptCheck.profileOf(question).hangul, 0, reason: question);
      }
    });

    test('the seed has the core particles and the two negators', () {
      final words = (jsonDecode(read('translation_seed.json'))['words'] as Map)
          .cast<String, dynamic>();
      for (final w in [
        '은', '는', '이', '가', '을', '를', '의', '에', '에서', '도',
        '안', '못', '이에요', '예요', '입니다', '네', '아니요',
      ]) {
        expect(words.containsKey(w), isTrue, reason: w);
      }
      expect('${words['는']['translations'].first}', contains('topic'));
      expect('${words['못']['translations'].first}', contains('cannot'));
    });
  });
}
