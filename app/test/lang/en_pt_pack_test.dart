// The ninth shipped pair: English native, learning Brazilian Portuguese.
// API lookup, no dictionary. Shared acceptance harness plus Brazil-specific
// checks (celular/ônibus/você, never the European forms).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

import 'api_pair_checks.dart';

const _src = 'assets/packs/en-pt';

void main() {
  checkApiPair(const ApiPairSpec(
    id: 'en-pt',
    pack: LanguagePack.enPt,
    targetName: 'Portuguese',
    targetLower: 'pt',
    warmupProbe: 'Olá, como vai?',
    // Whole-word cues. Ordinary English words (a, o, do, as, no, legal) are
    // deliberately excluded so an English only field cannot pose as Portuguese.
    targetCues: [
      'os', 'um', 'uma', 'da', 'dos', 'das', 'na', 'ao', 'à', 'de', 'que',
      'quem', 'para', 'por', 'com', 'em', 'é', 'são', 'está', 'estou',
      'tenho', 'tem', 'não', 'você', 'ele', 'ela', 'nós', 'eles', 'elas',
      'muito', 'bem', 'obrigado', 'obrigada', 'olá', 'beleza', 'mas',
      'porque', 'hoje', 'amanhã', 'ontem', 'né', 'então', 'celular', 'gosta',
      'quais', 'posso', 'número', 'chá', 'café', 'sério', 'final', 'mais',
      'meio', 'quanto', 'custa',
    ],
    foreignTokens: [
      'guten tag', 'hola', 'bonjour', 'ciao', 'привет', 'こんにちは',
      '안녕하세요',
    ],
    seedWords: [
      'o', 'a', 'os', 'do', 'da', 'de', 'que', 'para', 'por', 'com', 'em',
      'é', 'são', 'tenho', 'não', 'você', 'obrigado', 'beleza', 'hoje',
    ],
    approvalTargetWords: ['sim', 'claro', 'beleza', 'com certeza', 'vamos'],
    suggestionTargetPhrases: [
      'e se', 'melhor', 'ao invés de', 'outra ideia', 'prefiro',
    ],
    firstTopicQuestion: 'What movies do you like?',
    firstTopicTarget: 'De quais filmes você gosta?',
    translateTargetExample: 'Olá, como vai?',
    explainChunk: 'um pneu furado',
    correctWrong: 'Eu sou 25 anos.',
    correctRight: 'Eu tenho 25 anos.',
  ));

  group('en-pt: Brazilian Portuguese-specific content', () {
    String read(String f) => File('$_src/$f').readAsStringSync();

    test('the language codes and endonym are right', () {
      expect(LanguagePack.enPt.title, 'English → Português');
      expect(LanguagePair.nameOf('pt'), 'Portuguese');
      expect(LanguagePair.scriptFamily['pt'], 'latin');
      expect(LanguagePair.parseId('en-pt'), (native: 'en', target: 'pt'));
    });

    test('the quality section pins the real Brazilian traps', () {
      final m = read('master.md');
      for (final phrase in [
        'ter for age',
        'gostar needs the preposition de',
        'atual',
        'prejuízo',
        'Brazilian Portuguese',
        'celular',
      ]) {
        expect(m, contains(phrase), reason: phrase);
      }
    });

    test('European Portuguese forms never appear in the pack', () {
      final all = <String>[
        for (final f in [
          ...LanguagePack.files.map((e) => e.name),
          'translation_seed.json',
        ])
          read(f),
      ].join('\n');
      for (final word in ['telemóvel', 'autocarro', 'facto']) {
        expect(all.toLowerCase(), isNot(contains(word)), reason: word);
      }
    });

    test('topics use Portuguese accents and tildes', () {
      final topics = (read('topics.jsonl')
              .trim()
              .split('\n')
              .where((l) => l.trim().isNotEmpty)
              .map(jsonDecode)
              .toList())
          .cast<Map<String, dynamic>>();
      expect(topics.any((t) => '${t['target']}'.contains('ã')), isTrue);
      expect(topics.any((t) => '${t['target']}'.contains('ç')), isTrue);
    });

    test('the seed has the contractions and the ter/ser pair', () {
      final words = (jsonDecode(read('translation_seed.json'))['words'] as Map)
          .cast<String, dynamic>();
      for (final w in [
        'o', 'a', 'os', 'as', 'do', 'da', 'no', 'na', 'ao', 'à', 'de',
        'é', 'são', 'está', 'tenho', 'tem', 'não', 'você', 'obrigado',
        'obrigada', 'beleza',
      ]) {
        expect(words.containsKey(w), isTrue, reason: w);
      }
      expect('${words['tenho']['translations'].first}', contains('ter'));
      expect('${words['você']['translations'].first}', contains('Brazilian'));
    });
  });
}
