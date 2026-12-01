import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/topic/topic.dart';

const _addedTopics = {
  'nearby-place',
  'recent-learning',
  'relax',
  'early-or-late',
  'rainy-day',
  'new-skill',
  'local-recommendation',
  'signature-dish',
  'stay-fit',
  'solo-time',
  'birthday',
  'household-chores',
  'planning-style',
  'laughter',
  'try-something',
  'quiet-or-lively',
  'special-occasions',
  'everyday-carry',
  'simple-meal',
  'unexpected-free-hour',
};

List<Map<String, dynamic>> _readJsonl(String path) =>
    File(path)
        .readAsLinesSync()
        .where((line) => line.trim().isNotEmpty)
        .map((line) => (jsonDecode(line) as Map).cast<String, dynamic>())
        .toList();

void main() {
  group('prepared topic catalogs', () {
    for (final pair in [
      'en-fr',
      'en-es',
      'en-de',
      'en-it',
      'en-pt',
      'en-ko',
      'ru-en',
      'ru-jp',
    ]) {
      test('$pair has all 20 new, bilingual openers', () {
        final rows = _readJsonl('assets/packs/$pair/topics.jsonl');
        final labels = rows.map((row) => row['topic']).toList();

        expect(labels.toSet().length, labels.length, reason: 'duplicate topic');
        expect(labels.where(_addedTopics.contains).toSet(), _addedTopics);
        for (final row in rows) {
          expect('${row['question']}'.trim(), isNotEmpty, reason: '$pair $row');
          expect('${row['target']}'.trim(), isNotEmpty, reason: '$pair $row');
        }
      });
    }

    test(
      'built-in English-Japanese seed is complete and has repaired text',
      () {
        final rows = topicSeedJsonl
            .trim()
            .split('\n')
            .map((line) => (jsonDecode(line) as Map).cast<String, dynamic>())
            .toList();
        final byTopic = {for (final row in rows) row['topic']: row};

        expect(rows.length, 65);
        expect(byTopic.keys.where(_addedTopics.contains).toSet(), _addedTopics);
        expect(byTopic['friends']?['japanese'], '友達とは普段何をしますか');
        expect(byTopic['plans']?['japanese'], '来月は何をする予定ですか');
        expect(byTopic['food']?['japanese'], '一番好きな食べ物は何ですか');
        expect(topicSeedJsonl, isNot(contains('友だちゃん')));
        expect(topicSeedJsonl, isNot(contains('よこい')));
      },
    );

    test('the Russian-Japanese pack repairs the known bad translations', () {
      final rows = _readJsonl('assets/packs/ru-jp/topics.jsonl');
      final byTopic = {for (final row in rows) row['topic']: row};

      expect(byTopic['friends']?['target'], '友達とは普段何をしますか');
      expect(byTopic['plans']?['target'], '来月は何をする予定ですか');
      expect(byTopic['work']?['target'], 'どんな仕事をしていますか');
      expect(byTopic['learning']?['target'], 'どうして日本語を勉強しているんですか');
      expect(rows.toString(), isNot(contains('友だちゃん')));
      expect(rows.toString(), isNot(contains('よこい')));
    });
  });
}
