// The sixth shipped pair: English native, learning French. API lookup, no
// dictionary. Shared acceptance harness plus French-specific checks.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

import 'api_pair_checks.dart';

const _src = 'assets/packs/en-fr';

void main() {
  checkApiPair(const ApiPairSpec(
    id: 'en-fr',
    pack: LanguagePack.enFr,
    targetName: 'French',
    targetLower: 'fr',
    warmupProbe: 'Bonjour, comment ça va ?',
    targetCues: [
      'le', 'la', 'les', 'un', 'une', 'des', 'du', 'est', 'sont', 'ne', 'pas',
      'je', 'tu', 'il', 'elle', 'nous', 'vous', 'ils', 'elles', 'très', 'bon',
      'bonjour', 'merci', 'oui', 'mais', 'avec', 'pour', 'dans', 'sur', 'au',
      'aux', 'quels', 'quel', 'quelle', 'quelles', 'comment', 'où', 'pourquoi',
      'quand', "aujourd'hui", 'demain', 'hier', 'ça', 'voilà', 'allez', 'café',
      'thé', 'temps', 'fait', 'faites', 'aimez', 'suis', 'cinéma', 'marché',
      'français',
    ],
    foreignTokens: [
      'guten tag', 'hola', 'ciao', 'obrigado', 'привет', 'こんにちは',
      '안녕하세요',
    ],
    seedWords: [
      'le', 'la', 'les', 'un', 'du', 'est', 'ne', 'pas', 'merci', 'bonjour',
      "aujourd'hui",
    ],
    approvalTargetWords: ['oui', "d'accord", 'allez', 'vas-y', 'bien sûr'],
    suggestionTargetPhrases: [
      'et si', 'mieux', 'à la place', 'une autre idée', 'je préfère',
    ],
    firstTopicQuestion: 'What movies do you like?',
    firstTopicTarget: 'Quels films aimez-vous ?',
    translateTargetExample: 'Bonjour, comment ça va ?',
    explainChunk: 'un pneu crevé',
    correctWrong: 'Je suis 25 ans.',
    correctRight: "J'ai 25 ans.",
  ));

  group('en-fr: French-specific content', () {
    String read(String f) => File('$_src/$f').readAsStringSync();

    test('the language codes and endonym are right', () {
      expect(LanguagePack.enFr.title, 'English → Français');
      expect(LanguagePair.nameOf('fr'), 'French');
      expect(LanguagePair.scriptFamily['fr'], 'latin');
      expect(LanguagePair.parseId('en-fr'), (native: 'en', target: 'fr'));
    });

    test('the quality section pins the real French traps', () {
      final m = read('master.md');
      for (final phrase in [
        'avoir for age',
        'partitive articles',
        'passé composé',
        'actuel',
        'librairie',
        'tu vois',
      ]) {
        expect(m, contains(phrase), reason: phrase);
      }
    });

    test('topics use French accents and elisions', () {
      final topics = (read('topics.jsonl')
              .trim()
              .split('\n')
              .where((l) => l.trim().isNotEmpty)
              .map(jsonDecode)
              .toList())
          .cast<Map<String, dynamic>>();
      expect(topics.any((t) => '${t['target']}'.contains('é')), isTrue);
      expect(topics.any((t) => '${t['target']}'.contains("'")), isTrue);
      for (final t in topics) {
        expect('${t['target']}', isNot(contains('Que allez')));
      }
    });

    test('the seed has the articles and the etre/avoir pair', () {
      final words = (jsonDecode(read('translation_seed.json'))['words'] as Map)
          .cast<String, dynamic>();
      for (final w in [
        'le', 'la', 'les', 'un', 'une', 'des', 'du', 'de la', 'est', 'ai',
        'ne', 'pas', "aujourd'hui",
      ]) {
        expect(words.containsKey(w), isTrue, reason: w);
      }
      expect('${words['ai']['translations'].first}', contains('avoir'));
      expect('${words['ne']['translations'].first}', contains('negation'));
    });
  });
}
