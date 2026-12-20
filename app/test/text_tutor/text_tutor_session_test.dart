import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_session.dart';

void main() {
  late Directory tmp;

  setUp(
    () => tmp = Directory.systemTemp.createTempSync('text_tutor_store_test'),
  );
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'sessions round-trip with per-chunk chats, translations and explanations',
    () async {
      final store = TextTutorStore(tmp.path);
      final created = store.create(
        'Hello world. This is a test.\n${'x' * 60}. ${'y' * 60}.',
        chunkSize: TextTutorChunkSize.normal,
      );
      created.conversations['0'] = const [
        TextTutorTurn(role: 'user', text: 'What does hello mean?'),
      ];
      created.translations['0'] = 'こんにちは世界。';
      created.explanations['1'] = 'Second chunk explanation';

      await store.save([created]);
      final loaded = await TextTutorStore(tmp.path).load();
      expect(loaded, hasLength(1));
      expect(loaded.first.id, created.id);
      expect(loaded.first.title, 'Hello world. This is a');
      expect(loaded.first.chunks, hasLength(2));
      expect(
        loaded.first.conversations['0']!.single.text,
        'What does hello mean?',
      );
      expect(loaded.first.translations['0'], 'こんにちは世界。');
      expect(loaded.first.explanations['1'], 'Second chunk explanation');
    },
  );

  test('a missing or corrupt file reads as empty, never throws', () async {
    await File('${tmp.path}/text_tutor_sessions.json')
        .writeAsString('not json');
    expect(await TextTutorStore(tmp.path).load(), isEmpty);
  });

  test('title is derived from the opening words', () {
    expect(TextTutorSession.titleFor('  A  b c d e f g  '), 'A b c d e');
    expect(TextTutorSession.titleFor(''), 'Untitled');
  });
}
