import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/output/reply_parser.dart';
import 'package:kotoba/src/core/brain/session/session_store.dart';
import 'package:kotoba/src/core/storage/app_storage.dart';

Future<String> tempRoot() async {
  final d = await Directory.systemTemp.createTemp('kotoba_session_');
  return d.path;
}

void main() {
  late String root;
  late AppStorage storage;

  setUp(() async {
    root = await tempRoot();
    storage = AppStorage(root);
    await storage.init();
  });

  tearDown(() async {
    await Directory(root).delete(recursive: true);
  });

  test('empty session loads as empty', () async {
    final s = SessionStore(storage, 'cafe');
    await s.load();
    expect(s.turns, isEmpty);
  });

  test('append persists user and assistant turns with meta', () async {
    final s = SessionStore(storage, 'cafe');
    await s.append(StoredTurn(role: 'user', text: 'こんにちは'));
    await s.append(
      StoredTurn(
        role: 'assistant',
        text: 'こんにちは！',
        meta: const ReplyMeta(notes: ['Hello!'], translations: ['Hello!']),
      ),
    );

    final s2 = SessionStore(storage, 'cafe');
    await s2.load();
    expect(s2.turns, hasLength(2));
    expect(s2.turns[0].text, 'こんにちは');
    expect(s2.turns[1].meta?.notes, ['Hello!']);
    expect(s2.turns[1].meta?.translations, ['Hello!']);
  });

  test('charSize accounts the transcript', () async {
    final s = SessionStore(storage, 'cafe');
    await s.append(StoredTurn(role: 'user', text: 'こんにちは'));
    expect(s.charSize, greaterThan(0));
  });

  test('id round-trips through persistence', () async {
    final s = SessionStore(storage, 'cafe');
    await s.append(
      StoredTurn(role: 'assistant', text: 'answer', id: 'msg-123'),
    );
    final s2 = SessionStore(storage, 'cafe');
    await s2.load();
    expect(s2.turns.single.id, 'msg-123');
  });

  test('the chat language pair round-trips through persistence', () async {
    final s = SessionStore(storage, 'japanese-chat')..languagePairId = 'eng-jp';
    await s.append(StoredTurn(role: 'user', text: 'こんにちは'));
    await s.append(StoredTurn(role: 'assistant', text: 'こんにちは！'));

    final s2 = SessionStore(storage, 'japanese-chat');
    await s2.load();
    expect(s2.languagePairId, 'eng-jp');
    expect(s2.turns, hasLength(2));

    // Retagging does not lose the transcript or re-date the chat.
    final before = s2.updatedAt;
    await s2.setLanguagePair('en-de');
    final s3 = SessionStore(storage, 'japanese-chat');
    await s3.load();
    expect(s3.languagePairId, 'en-de');
    expect(s3.turns, hasLength(2));
    expect(s3.updatedAt, before);
  });

  test('a legacy chat without a stored pair stays null', () async {
    final s = SessionStore(storage, 'legacy');
    await s.append(StoredTurn(role: 'user', text: 'hello'));
    final s2 = SessionStore(storage, 'legacy');
    await s2.load();
    expect(s2.languagePairId, isNull);
  });

  test('mode round-trips through persistence', () async {
    final s = SessionStore(storage, 'cafe');
    await s.append(StoredTurn(role: 'user', text: 'hi', mode: 'learn'));
    await s.append(StoredTurn(role: 'assistant', text: 'ok', mode: 'learn'));

    final s2 = SessionStore(storage, 'cafe');
    await s2.load();
    expect(s2.turns[0].mode, 'learn');
    expect(s2.turns[1].mode, 'learn');
  });
}
