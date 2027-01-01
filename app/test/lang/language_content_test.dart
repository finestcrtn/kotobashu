import 'dart:convert';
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
    final learning = enUk.topics().firstWhere((t) => t.topic == 'learning');
    expect(learning.question, contains('this language'));
    expect(learning.target, contains('цю мову'));
    expect(await enUk.scenarios(), isNotEmpty);
    // Roleplay intro and initiator are universal and mention the target name.
    expect(enUk.introTemplate(), contains('{setting}'));
    expect(enUk.initiatorTemplate().toLowerCase(), contains('ukrainian'));
    expect(enUk.checks().approvalWords, isNotEmpty);
  });

  test('topics never duplicate the target language or hardcode Japanese', () async {
    const pairs = [
      LanguagePair(target: 'ru', native_: 'cs'),
      LanguagePair(target: 'ru', native_: 'fr'),
      LanguagePair(target: 'de', native_: 'pl'),
      LanguagePair(target: 'ar', native_: 'es'),
      LanguagePair(target: 'ja', native_: 'en'),
      LanguagePair(target: 'en', native_: 'ja'),
      LanguagePair(target: 'uk', native_: 'en'),
    ];
    for (final pair in pairs) {
      final c = LanguageContent(pair);
      await c.load();
      final topics = c.topics();
      expect(topics.length, greaterThanOrEqualTo(50), reason: pair.id);
      for (final t in topics) {
        expect(t.question.trim(), isNotEmpty, reason: '${pair.id}/${t.topic}');
        expect(t.question, isNot(t.target),
            reason: '${pair.id}/${t.topic} duplicated the question');
        expect(t.question.toLowerCase(), isNot(contains('japanese')),
            reason: '${pair.id}/${t.topic} hardcoded Japanese');
        expect(t.question.toLowerCase(), isNot(contains('япон')),
            reason: '${pair.id}/${t.topic} hardcoded Japanese');
      }
      final learning = topics.firstWhere((t) => t.topic == 'learning');
      expect(learning.question, isNotEmpty);
      expect(learning.target, isNotEmpty);
    }
  });

  test('every supported language has the full shared topic set', () {
    final canonical = _readTopics('en');
    expect(canonical.length, 84);
    for (final code in LanguagePair.supportedLanguages) {
      final map = _readTopics(code);
      expect(map.keys.toSet(), canonical.keys.toSet(), reason: code);
      for (final e in map.entries) {
        expect(e.value.trim(), isNotEmpty, reason: '$code/${e.key}');
      }
    }
  });

  test('missing native topic file falls back to English question, not duplication',
      () async {
    final c = LanguageContent(const LanguagePair(target: 'ru', native_: 'cs'));
    await c.load(bundle: (name) async {
      if (name == 'topics_cs.jsonl') return null;
      final f = File('assets/langs/$name');
      return f.existsSync() ? f.readAsStringSync() : null;
    });
    final learning = c.topics().firstWhere((t) => t.topic == 'learning');
    expect(learning.question, contains('this language'));
    expect(learning.question, isNot(learning.target));
    expect(learning.target, contains('этот язык'));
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

Map<String, String> _readTopics(String code) {
  final out = <String, String>{};
  for (final line
      in File('assets/langs/topics_$code.jsonl').readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final d = jsonDecode(line) as Map<String, dynamic>;
    out[d['topic'] as String] = d['text'] as String;
  }
  return out;
}
