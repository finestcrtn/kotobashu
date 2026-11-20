// The eighth shipped pair: English native, learning Italian. API lookup, no
// dictionary. Shared acceptance harness plus Italian-specific checks.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

import 'api_pair_checks.dart';

const _src = 'assets/packs/en-it';

void main() {
  checkApiPair(const ApiPairSpec(
    id: 'en-it',
    pack: LanguagePack.enIt,
    targetName: 'Italian',
    targetLower: 'it',
    warmupProbe: 'Ciao, come stai?',
    targetCues: [
      'il', 'lo', 'gli', 'le', 'un', 'una', 'del', 'della', 'di', 'da', 'per',
      'con', 'su', 'è', 'sono', 'ho', 'hai', 'ha', 'non', 'che', 'perché',
      'dove', 'quando', 'quanto', 'mi', 'ti', 'si', "c'è", 'molto', 'bene',
      'grazie', 'ciao', 'prego', 'sì', 'ma', 'oggi', 'domani', 'ieri', 'beh',
      'cioè', 'dai', 'allora', 'tempo', 'fa', 'fai', 'piace', 'piacciono',
      'caffè', 'puoi', 'sei', 'italiano', 'mercato', 'più',
    ],
    foreignTokens: [
      'guten tag', 'hola', 'bonjour', 'obrigado', 'привет', 'こんにちは',
      '안녕하세요',
    ],
    seedWords: [
      'il', 'lo', 'la', 'i', 'gli', 'le', 'del', 'della', 'è', 'sono', 'ho',
      'non', 'perché', "c'è", 'grazie', 'ciao',
    ],
    approvalTargetWords: ['sì', 'va bene', "d'accordo", 'certo', 'dai'],
    suggestionTargetPhrases: [
      'e se', 'meglio', 'invece', "un'altra idea", 'preferisco',
    ],
    firstTopicQuestion: 'What movies do you like?',
    firstTopicTarget: 'Che film ti piacciono?',
    translateTargetExample: 'Ciao, come stai?',
    explainChunk: 'una gomma a terra',
    correctWrong: 'Io sono 25 anni.',
    correctRight: 'Io ho 25 anni.',
  ));

  group('en-it: Italian-specific content', () {
    String read(String f) => File('$_src/$f').readAsStringSync();

    test('the language codes and endonym are right', () {
      expect(LanguagePack.enIt.title, 'English → Italiano');
      expect(LanguagePair.nameOf('it'), 'Italian');
      expect(LanguagePair.scriptFamily['it'], 'latin');
      expect(LanguagePair.parseId('en-it'), (native: 'en', target: 'it'));
    });

    test('the quality section pins the real Italian traps', () {
      final m = read('master.md');
      for (final phrase in [
        'avere for age',
        'passato prossimo',
        'da versus per',
        'attuale',
        'libreria',
        'Mi piace',
      ]) {
        expect(m, contains(phrase), reason: phrase);
      }
    });

    test('topics use Italian accents and elisions', () {
      final topics = (read('topics.jsonl')
              .trim()
              .split('\n')
              .where((l) => l.trim().isNotEmpty)
              .map(jsonDecode)
              .toList())
          .cast<Map<String, dynamic>>();
      expect(topics.any((t) => '${t['target']}'.contains('à')), isTrue);
      expect(topics.any((t) => '${t['target']}'.contains("'")), isTrue);
    });

    test('the seed has the articles and the avere/essere pair', () {
      final words = (jsonDecode(read('translation_seed.json'))['words'] as Map)
          .cast<String, dynamic>();
      for (final w in [
        'il', 'lo', 'la', 'i', 'gli', 'le', 'del', 'della', 'di', 'da',
        'per', 'è', 'sono', 'ho', 'hai', 'non', "c'è", 'ci sono',
      ]) {
        expect(words.containsKey(w), isTrue, reason: w);
      }
      expect('${words['ho']['translations'].first}', contains('avere'));
      expect('${words['sono']['translations'].first}', contains('essere'));
    });
  });
}
