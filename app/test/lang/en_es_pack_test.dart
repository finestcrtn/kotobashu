// The fifth shipped pair: English native, learning Spanish. API lookup, no
// dictionary. Uses the shared acceptance harness so every tool, every language
// role and the no-third-language rule are checked the same way as every other
// English-native pair.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/core/stt/script_check.dart';

import 'api_pair_checks.dart';

const _src = 'assets/packs/en-es';

void main() {
  checkApiPair(const ApiPairSpec(
    id: 'en-es',
    pack: LanguagePack.enEs,
    targetName: 'Spanish',
    targetLower: 'es',
    warmupProbe: 'Hola, ¿cómo estás?',
    targetCues: [
      'el', 'la', 'los', 'las', 'un', 'una', 'que', 'qué', 'cómo', 'cuál',
      'dónde', 'cuándo', 'cuánto', 'quién', 'por', 'para', 'con', 'de', 'del',
      'al', 'en', 'es', 'está', 'estás', 'estoy', 'no', 'sí', 'más', 'muy',
      'bien', 'vale', 'tienes', 'hay', 'gusta', 'gustan', 'te', 'tus', 'tu',
      'hace', 'puedes', 'puedo', 'voy', 'vas', 'ayer', 'hoy', 'mañana',
      'gracias', 'hola', 'algún', 'té', 'café', 'esta',
    ],
    foreignTokens: [
      'guten tag', 'bonjour', 'ciao', 'obrigado', 'привет', 'こんにちは',
      '안녕하세요',
    ],
    seedWords: [
      'el', 'la', 'que', 'por', 'para', 'es', 'está', 'no', 'gracias', 'vale',
    ],
    approvalTargetWords: ['sí', 'vale', 'claro', 'dale', 'de acuerdo'],
    suggestionTargetPhrases: [
      '¿y si?', 'mejor', 'en vez de', 'otra idea', 'prefiero',
    ],
    firstTopicQuestion: 'What movies do you like?',
    firstTopicTarget: '¿Qué películas te gustan?',
    translateTargetExample: 'Hola, ¿cómo estás?',
    explainChunk: 'una rueda pinchada',
    correctWrong: 'Yo es cansado hoy.',
    correctRight: 'Yo estoy cansado hoy.',
  ));

  group('en-es: Spanish-specific content', () {
    String read(String f) => File('$_src/$f').readAsStringSync();

    test('the language codes and endonym are right', () {
      expect(LanguagePack.enEs.title, 'English → Español');
      expect(LanguagePair.nameOf('es'), 'Spanish');
      expect(LanguagePair.scriptFamily['es'], 'latin');
      expect(LanguagePair.parseId('en-es'),
          (native: 'en', target: 'es'));
    });

    test('the quality section pins the real Spanish traps', () {
      final m = read('master.md');
      for (final phrase in [
        'ser vs estar',
        'por vs para',
        'subjunctive',
        'El actual presidente',
        'la librería',
        '¿en serio?',
      ]) {
        expect(m, contains(phrase), reason: phrase);
      }
    });

    test('topics use Spanish punctuation and accents', () {
      final topics = (read('topics.jsonl')
              .trim()
              .split('\n')
              .where((l) => l.trim().isNotEmpty)
              .map(jsonDecode)
              .toList())
          .cast<Map<String, dynamic>>();
      expect(topics.any((t) => '${t['target']}'.contains('¿')), isTrue);
      expect(topics.any((t) => '${t['target']}'.contains('á')), isTrue);
      for (final t in topics) {
        expect(ScriptCheck.profileOf('${t['target']}').latin, greaterThan(0));
      }
    });

    test('the seed has the articles and the ser/estar pair', () {
      final words = (jsonDecode(read('translation_seed.json'))['words']
              as Map)
          .cast<String, dynamic>();
      for (final w in [
        'el', 'la', 'los', 'las', 'un', 'una', 'del', 'al', 'es', 'está',
        'por', 'para', 'sí', 'si',
      ]) {
        expect(words.containsKey(w), isTrue, reason: w);
      }
      expect('${words['está']['translations'].first}', contains('estar'));
      expect('${words['sí']['translations'].first}', contains('yes'));
    });
  });
}
