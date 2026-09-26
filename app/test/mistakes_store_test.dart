import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/mistake_store.dart';

void main() {
  late Directory tmp;
  String dbPath() => '${tmp.path}/mistakes_log.jsonl';

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('mistakes_test');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('add + reload round-trip', () async {
    final store = MistakeStore(dbPath());
    await store.load();
    expect(store.entries, isEmpty);
    await store.addOrBump(
      original: '寿司を好きです。',
      corrected: '寿司が好きです。',
      explanations: 'が with 好き.',
      timestamp: 1000,
    );
    expect(store.entries, hasLength(1));
    expect(store.totalCount, 1);

    final reloaded = MistakeStore(dbPath());
    await reloaded.load();
    expect(reloaded.entries, hasLength(1));
    expect(reloaded.entries.single.original, '寿司を好きです。');
    expect(reloaded.entries.single.corrected, '寿司が好きです。');
    expect(reloaded.entries.single.explanations, 'が with 好き.');
  });

  test('same original dedups and bumps count', () async {
    final store = MistakeStore(dbPath());
    await store.load();
    await store.addOrBump(
        original: 'a', corrected: 'b', explanations: 'e', timestamp: 1);
    await store.addOrBump(
        original: 'a', corrected: 'b2', explanations: 'e2', timestamp: 2);
    expect(store.entries, hasLength(1));
    expect(store.entries.single.count, 2);
    expect(store.entries.single.corrected, 'b2');
    expect(store.totalCount, 2);
  });

  test('delete and clear', () async {
    final store = MistakeStore(dbPath());
    await store.load();
    await store.addOrBump(
        original: 'a', corrected: 'b', explanations: '', timestamp: 1);
    await store.addOrBump(
        original: 'c', corrected: 'd', explanations: '', timestamp: 2);
    await store.delete('a');
    expect(store.entries.map((e) => e.original), ['c']);
    await store.clear();
    expect(store.entries, isEmpty);
    final reloaded = MistakeStore(dbPath());
    await reloaded.load();
    expect(reloaded.entries, isEmpty);
  });

  test('malformed lines skipped, never fatal', () async {
    final file = File(dbPath());
    await file.parent.create(recursive: true);
    await file.writeAsString(
        '{"original": "a", "corrected": "b", "explanations": "", "timestamp": 1, "count": 1}\n'
        'not json at all\n'
        '{"original": "", "corrected": "b"}\n'
        '\n'
        '{"original": "c", "corrected": "d", "explanations": "x", "timestamp": 2}\n');
    final store = MistakeStore(dbPath());
    await store.load();
    expect(store.entries.map((e) => e.original), ['c', 'a']);
  });
}
