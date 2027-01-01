import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_course.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_resource.dart';
import 'package:kotoba/src/features/custom_drill/custom_drill_store.dart';

void main() {
  late Directory tmp;
  late CustomDrillStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('custom_drill_store_test');
    store = CustomDrillStore(tmp.path);
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  DrillResource resource({
    String topic = 'sport',
    DrillLevel level = DrillLevel.normal,
    String target = 'ja',
    String native = 'en',
  }) => DrillResource(
    topic: topic,
    level: level,
    targetLang: target,
    nativeLang: native,
    source: DrillResourceSource.generated,
    words: const [
      DrillWord(word: '水', meaning: 'water', pos: 'noun'),
      DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
    ],
    sentences: const [],
  );

  test('saves, loads, overwrites and deletes generated resources', () async {
    await store.saveGenerated(resource());
    var loaded = await store.loadGenerated();
    expect(loaded.length, 1);
    expect(loaded.single.topic, 'sport');

    // Same pair + level + topic overwrites the cached file.
    await store.saveGenerated(
      DrillResource(
        topic: 'sport',
        level: DrillLevel.normal,
        targetLang: 'ja',
        nativeLang: 'en',
        source: DrillResourceSource.generated,
        words: const [
          DrillWord(word: '水', meaning: 'water', pos: 'noun'),
          DrillWord(word: '火', meaning: 'fire', pos: 'noun'),
          DrillWord(word: 'パン', meaning: 'bread', pos: 'noun'),
        ],
        sentences: const [],
      ),
    );
    loaded = await store.loadGenerated();
    expect(loaded.length, 1);
    expect(loaded.single.words.length, 3);

    await store.saveGenerated(resource(level: DrillLevel.beginner));
    await store.saveGenerated(resource(topic: 'food'));
    expect((await store.loadGenerated()).length, 3);

    expect(
      (await store.loadGenerated(
        pair: const LanguagePair(target: 'ja', native_: 'en'),
      )).length,
      3,
    );
    expect(
      await store.loadGenerated(
        pair: const LanguagePair(target: 'es', native_: 'en'),
      ),
      isEmpty,
    );

    await store.deleteGenerated(resource());
    expect((await store.loadGenerated()).length, 2);
  });

  test('cache key separates pairs, levels and weird unicode topics', () async {
    expect(
      store.filePathFor(resource(topic: '旅行')),
      isNot(store.filePathFor(resource(topic: '料理'))),
    );
    expect(
      store.filePathFor(resource(level: DrillLevel.normal)),
      isNot(store.filePathFor(resource(level: DrillLevel.intermediate))),
    );
    expect(
      store.filePathFor(resource(level: DrillLevel.beginner)),
      isNot(store.filePathFor(resource(level: DrillLevel.normal))),
    );
    expect(
      store.filePathFor(resource(target: 'ja')),
      isNot(store.filePathFor(resource(target: 'es'))),
    );
  });

  test('migrates legacy level filenames on load', () async {
    await store.saveGenerated(resource(level: DrillLevel.normal));
    final newPath = store.filePathFor(resource(level: DrillLevel.normal));
    expect(newPath, contains('_normal_'));
    final legacyPath = newPath.replaceFirst('_normal_', '_easy_');
    final newFile = File(newPath);
    final legacyFile = File(legacyPath)..parent.createSync(recursive: true);
    newFile.renameSync(legacyPath);
    legacyFile.writeAsStringSync(
      legacyFile.readAsStringSync().replaceFirst(
        '"version":2',
        '"version":1',
      ).replaceFirst('"level":"normal"', '"level":"easy"'),
    );

    final loaded = await store.loadGenerated();
    expect(loaded.single.level, DrillLevel.normal);
    expect(File(newPath).existsSync(), isTrue);
    expect(File(legacyPath).existsSync(), isFalse);
  });

  test('corrupt cache files are skipped', () async {
    final dir = Directory('${tmp.path}/custom_drill/resources');
    await dir.create(recursive: true);
    await File('${dir.path}/broken.json').writeAsString('not json');
    await store.saveGenerated(resource());
    final loaded = await store.loadGenerated();
    expect(loaded.length, 1);
    expect(loaded.single.topic, 'sport');
  });

  test(
    'card rotation prioritizes missed, then unused, then least recent',
    () async {
      const pair = LanguagePair(target: 'ja', native_: 'en');
      final keys = ['a', 'b', 'c', 'd'];
      expect(
        pickCardsForRotation(
          items: keys,
          stats: const {},
          keyOf: (k) => k,
          limit: 2,
        ),
        ['a', 'b'],
      );

      await store.markCardsUsed(pair, ['a'], nowMs: 100);
      var stats = await store.loadCardStats();
      expect(
        pickCardsForRotation(
          items: keys,
          stats: stats,
          keyOf: (k) => drillCardStatKey(pair, k),
          limit: 2,
        ),
        ['b', 'c'],
      );

      await store.markCardsUsed(pair, ['b'], nowMs: 200);
      await store.markCardMissed(pair, 'a', nowMs: 300);
      stats = await store.loadCardStats();
      final ordered = orderCardsForRotation(
        items: keys,
        stats: stats,
        keyOf: (k) => drillCardStatKey(pair, k),
      );
      expect(ordered.first, 'a', reason: 'missed word comes back first');
      expect(ordered[1], 'c', reason: 'unused words come before used ones');
      expect(ordered[2], 'd');

      // Using a missed word again clears the pending-review flag.
      await store.markCardsUsed(pair, ['a'], nowMs: 400);
      stats = await store.loadCardStats();
      expect(stats[drillCardStatKey(pair, 'a')]!.needsReview, isFalse);
      expect(
        orderCardsForRotation(
          items: keys,
          stats: stats,
          keyOf: (k) => drillCardStatKey(pair, k),
        ),
        ['c', 'd', 'b', 'a'],
      );
      // Stats survive a new store instance (persisted on disk).
      final reopened = CustomDrillStore(tmp.path);
      expect((await reopened.loadCardStats()).length, 2);
    },
  );

  test('card stats are scoped by language pair', () async {
    const ja = LanguagePair(target: 'ja', native_: 'en');
    const es = LanguagePair(target: 'es', native_: 'en');
    await store.markCardMissed(ja, '水', nowMs: 10);
    final stats = await store.loadCardStats();
    expect(stats.containsKey(drillCardStatKey(ja, '水')), isTrue);
    expect(stats.containsKey(drillCardStatKey(es, '水')), isFalse);
  });

  test('legacy courses migrate old level names', () {
    Map<String, dynamic> legacy(String level) => {
      'id': 'legacy-id',
      'topic': 'family',
      'level': level,
      'targetLang': 'ja',
      'nativeLang': 'en',
      'lessonTopics': ['People', 'Home'],
      'completedLessons': [1],
    };
    expect(DrillCourse.tryParse(legacy('easy'))!.level, DrillLevel.normal);
    expect(
      DrillCourse.tryParse(legacy('normal'))!.level,
      DrillLevel.intermediate,
    );
    expect(
      DrillCourse.tryParse(legacy('advanced'))!.level,
      DrillLevel.advanced,
    );
    final current = legacy('normal')..['version'] = 2;
    expect(DrillCourse.tryParse(current)!.level, DrillLevel.normal);
  });

}
