// Cards remember the language of the word they hold. Old databases have no
// language_code column at all, so opening them must migrate in place without
// losing a single card.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/srs/srs_card.dart';
import 'package:kotoba/src/features/srs/srs_store.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('srs_lang_test'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a new card keeps the language it was added under', () {
    final store = SrsStore.open('${tmp.path}/srs.db');
    addTearDown(store.close);
    final now = DateTime.now().millisecondsSinceEpoch;
    store.insertCard(
      expression: '鍋',
      reading: 'なべ',
      glossesJson: 'hot pot',
      contextSentence: '鍋を作る。',
      nowMs: now,
      languageCode: 'ja',
    );
    store.insertCard(
      expression: 'pentola',
      reading: 'pentola',
      glossesJson: 'pot',
      contextSentence: 'La pentola è calda.',
      nowMs: now,
      languageCode: 'it',
    );

    expect(store.findByExpression('鍋')!.languageCode, 'ja');
    expect(store.findByExpression('pentola')!.languageCode, 'it');
    expect(store.distinctLanguageCodes(), ['it', 'ja']);
  });

  test(
    'a legacy database is migrated and its cards survive with no language',
    () {
      final path = '${tmp.path}/legacy.db';
      final legacy = sqlite3.open(path);
      legacy.execute('''
      CREATE TABLE cards(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expression TEXT NOT NULL,
        reading TEXT NOT NULL,
        glosses_json TEXT NOT NULL DEFAULT '',
        context_sentence TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL,
        due INTEGER NOT NULL,
        state INTEGER NOT NULL DEFAULT 0,
        interval_days INTEGER NOT NULL DEFAULT 0,
        ease REAL NOT NULL DEFAULT 2.5,
        reps INTEGER NOT NULL DEFAULT 0,
        lapses INTEGER NOT NULL DEFAULT 0,
        remaining_steps INTEGER NOT NULL DEFAULT 0,
        deck_id INTEGER NOT NULL DEFAULT 1,
        custom_data TEXT NOT NULL DEFAULT ''
      );
    ''');
      legacy.execute(
        "INSERT INTO cards(expression, reading, created_at, due) VALUES ('古い', 'ふるい', 1, 1)",
      );
      legacy.dispose();

      final store = SrsStore.open(path);
      addTearDown(store.close);
      final card = store.findByExpression('古い');
      expect(card, isNotNull, reason: 'migration must not drop old cards');
      expect(
        card!.languageCode,
        isEmpty,
        reason: 'an old card has no language and gets no speaker button',
      );
      expect(store.distinctLanguageCodes(), isEmpty);
    },
  );

  test('editing a card preserves its language code', () {
    final store = SrsStore.open('${tmp.path}/srs.db');
    addTearDown(store.close);
    store.insertCard(
      expression: '锅',
      reading: 'guō',
      glossesJson: 'pot',
      contextSentence: '',
      nowMs: 1,
      languageCode: 'zh',
    );
    final card = store.findByExpression('锅')!;
    store.updateCard(card.copyWith(notes: 'my note'));
    expect(store.findByExpression('锅')!.languageCode, 'zh');
  });
}
