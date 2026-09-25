import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/memory/mistake_bank.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('kotoba_bank_');
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  MistakeBank bank() => MistakeBank('${dir.path}/mistakes.md');

  test('add/dedupe/merge count', () async {
    final b = bank();
    await b.load();
    b.add(MistakeEntry(said: 'パンの食べます', shouldSay: 'パンを食べます', why: 'particle'));
    b.add(MistakeEntry(said: 'パンの食べます', shouldSay: 'パンを食べます', why: 'particle'));
    expect(b.entries, hasLength(1));
    expect(b.entries.single.count, 2);
    expect(b.top(1).single.count, 2);
  });

  test('resolve removes an entry', () async {
    final b = bank();
    await b.load();
    b.add(MistakeEntry(said: 'A', shouldSay: 'B', why: 'x'));
    final removed = b.resolve('A', 'B');
    expect(removed, isNotNull);
    expect(b.isEmpty, isTrue);
    expect(b.resolve('A', 'B'), isNull);
  });

  test('invalid/empty entries are dropped', () async {
    final b = bank();
    await b.load();
    b.add(MistakeEntry(said: '', shouldSay: 'B'));
    b.add(MistakeEntry(said: 'A', shouldSay: '  '));
    expect(b.isEmpty, isTrue);
  });

  test('save + load round-trip through markdown', () async {
    final b = bank();
    await b.load();
    b.add(MistakeEntry(
      said: 'いきますます',
      shouldSay: 'いきます',
      why: 'wrong verb form',
      topic: 'verbs',
    ));
    b.add(MistakeEntry(said: 'その', shouldSay: 'それを', why: 'particle'));
    await b.save();

    final b2 = bank();
    await b2.load();
    expect(b2.entries, hasLength(2));
    expect(b2.entries.first.said, 'いきますます');
    expect(b2.entries.first.shouldSay, 'いきます');
    expect(b2.entries.first.why, 'wrong verb form');
    expect(b2.entries.first.topic, 'verbs');
  });

  test('promptBlock caps at 6 and formats compactly', () async {
    final b = bank();
    await b.load();
    for (var i = 0; i < 9; i++) {
      b.add(MistakeEntry(said: 'S$i', shouldSay: 'F$i', why: 'r$i'));
    }
    final block = b.promptBlock();
    expect(block, contains('<mistake-bank>'));
    expect(block, contains('</mistake-bank>'));
    expect('\n- '.allMatches(block).length, 6); // 6 bullets
    final empty = bank();
    await empty.load();
    expect(empty.promptBlock(), isEmpty);
  });
}