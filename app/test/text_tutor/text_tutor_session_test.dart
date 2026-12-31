import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_local_video.dart';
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

  test('a per-session subtitle offset shifts cue timings and survives saving',
      () async {
    final store = TextTutorStore(tmp.path);
    final session = store.create(
      'one two',
      localVideo: TextTutorLocalVideo(
        filePath: '/tmp/a.mkv',
        title: 'A',
        cues: const [
          TextTutorCue(text: '最初の文', startMs: 1000, endMs: 2500),
          TextTutorCue(text: '次の文', startMs: 3000, endMs: 4500),
        ],
      ),
    );
    expect(session.chunks.first.startMs, 1000);

    final delayed = session.copyWithSubtitleOffset(700);
    expect(delayed.chunks.map((c) => c.startMs).toList(), [1700, 3700]);
    expect(delayed.chunks.map((c) => c.endMs).toList(), [3200, 5200]);
    expect(delayed.chunkSize, session.chunkSize);
    expect(delayed.copyWithUpdated().subtitleOffsetMs, 700);
    expect(delayed.copyWithLastChunk(1).subtitleOffsetMs, 700);

    final earlier = session.copyWithSubtitleOffset(-1500);
    expect(earlier.chunks.first.startMs, 0);
    expect(earlier.chunks.first.endMs, 1000);
    expect(earlier.chunks.last.startMs, 1500);

    await store.save([delayed]);
    final loaded = (await TextTutorStore(tmp.path).load()).single;
    expect(loaded.subtitleOffsetMs, 700);
    expect(loaded.chunks.map((c) => c.startMs).toList(), [1700, 3700]);
  });
}
