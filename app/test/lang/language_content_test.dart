import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_content.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('per-language topics compose native + target for any pair', () async {
    final enJa = LanguageContent(
      const LanguagePair(target: 'ja', native_: 'en'),
    );
    await enJa.load();
    final topics = enJa.topics();
    expect(topics, isNotEmpty);
    final movies = topics.firstWhere((t) => t.topic == 'movies');
    expect(movies.question, isNotEmpty);
    expect(movies.target, isNotEmpty);
    // Pairing a different native language reuses the same Japanese target.
    final ruJa = LanguageContent(
      const LanguagePair(target: 'ja', native_: 'ru'),
    );
    await ruJa.load();
    final ruMovies = ruJa.topics().firstWhere((t) => t.topic == 'movies');
    expect(ruMovies.target, movies.target);
    expect(ruMovies.question, isNot(movies.question));
  });

  test('a brand-new pair works with per-language fallback content', () async {
    final enUk = LanguageContent(
      const LanguagePair(target: 'uk', native_: 'en'),
    );
    await enUk.load();
    expect(enUk.topics(), isNotEmpty);
    expect(await enUk.scenarios(), isNotEmpty);
    // Roleplay intro and initiator are universal and mention the target name.
    expect(enUk.introTemplate(), contains('{setting}'));
    expect(enUk.initiatorTemplate().toLowerCase(), contains('ukrainian'));
    expect(enUk.checks().approvalWords, isNotEmpty);
  });

  test('old per-pair prompt folders are gone; per-language assets exist',
      () async {
    expect(Directory('assets/packs').existsSync(), isFalse);
    expect(File('assets/langs/topics_en.jsonl').existsSync(), isTrue);
    expect(File('assets/langs/topics_ja.jsonl').existsSync(), isTrue);
    expect(File('assets/langs/roleplay_en.json').existsSync(), isTrue);
    expect(File('assets/langs/checks_ru.json').existsSync(), isTrue);
    // Optional dictionaries remain per pair.
    expect(File('assets/dictionaries/en-ja/jitendex.zip').existsSync(), isTrue);
    expect(File('assets/dictionaries/ru-en/en-ru.zip').existsSync(), isTrue);
  });
}
