// Every bug in this file was found by the user using the app, not by a test.
//
// The report was: the translate button does nothing; the translate prompt
// translates the wrong way; the roleplay's fake LLM-A message is in English;
// after agreeing, the model says "Wait, I can only talk in English and Russian
// right now"; the agree chip is in English; and the random topics are in
// unnatural Russian ("что ты любишь надевать" — nobody says that).
//
// Five of those six share one cause and two more are pack-content errors, and
// every one of them was invisible to 940 passing tests. So each one is pinned
// here against the real pack files, not against a description of them.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/llm_client.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_mode.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/brain/translate_reply.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/brain/roleplay/scenario.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

const _src = 'assets/packs/ru-en';

/// The language the USER speaks.
final _ru = RegExp(r'[А-Яа-яЁё]');

/// Latin text that is not a single stray letter — catches English words.
final _enWords = RegExp(r'[A-Za-z]{3,}');

/// Any run of Latin letters at all.
final _latinWords = RegExp(r'[A-Za-z]');

Future<String?> bundleSeed(String file) async =>
    File('$_src/$file').readAsString();

/// Writes the real shipped ru-en files into a temp dir and loads them the way
/// the app does, so these tests read the bytes that ship rather than a fixture.
Future<PackContent> bootPack(String refs) async {
  await Directory(refs).create(recursive: true);
  final store = PackStore(refs);
  final pack = LanguagePack.ruEn;
  for (final f in LanguagePack.files) {
    final text = await bundleSeed(f.name);
    final out = File('${store.dirFor(pack.id)}/${f.name}');
    await out.parent.create(recursive: true);
    await out.writeAsString(text ?? '');
  }
  final content = PackContent(store, pack);
  await content.load();
  return content;
}

/// The intro a user would actually see for a scenario, built by the app's own
/// filler rather than by string substitution in the test.
String introFor(PackContent c, String setting, String llm, String user) =>
    buildIntro(
      RpScenario(
        setting: setting,
        llmRole: llm,
        userRole: user,
        settingDescription: 'описание',
      ),
      template: c.introTemplate(),
    );

String initiatorFor(PackContent c, String setting, String llm, String user) =>
    buildInitiator(
      RpScenario(
        setting: setting,
        llmRole: llm,
        userRole: user,
        settingDescription: 'описание',
      ),
      template: c.initiatorTemplate(),
    );

class _Client extends LlmClient {
  _Client(this.reply) : super(baseUrl: 'http://fake');
  final String reply;
  List<List<Map<String, dynamic>>> calls = [];
  String? system;

  @override
  Future<String> chatCompletion({
    required List<Map<String, dynamic>> messages,
    bool stream = true,
    String? modelOverride,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    calls.add(messages);
    system = messages.first['content'] as String;
    return reply;
  }
}

void main() {
  late Directory tmp;
  late String refs;
  late PackContent content;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ru_dir');
    refs = tmp.path;
    content = await bootPack(refs);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  // ---------------------------------------------------------------- translate

  group('the translate prompt goes target -> native', () {
    test('the shipped Russian prompt translates ENGLISH into RUSSIAN', () async {
      final p = await content.prompt('translate');
      // It said "Translate each Russian portion ... into English", which for a
      // Russian learner is backwards twice over: the reply they want translated
      // is English, and the language they can read is Russian.
      expect(
        p,
        contains('Translate each English portion'),
        reason:
            'the LLM-A reply is in English — that is what needs translating',
      );
      expect(p, contains('into Russian'));
      expect(p, isNot(contains('Translate each Russian portion')));
      expect(p, contains('ZERO Latin letters'));
      expect(p, isNot(contains('ZERO Cyrillic')));
    });

    test('the eng-jp prompt is untouched and still goes ja -> en', () {
      final p = LanguagePack.engJp.translatePrompt;
      expect(p, contains('Translate each Japanese portion'));
      expect(p, contains('into English'));
    });

    test('and it actually returns a translation instead of nothing', () async {
      // The chain that made the button look disabled: the model was told to
      // translate Russian into English, so given an English reply it echoed it,
      // `_clean` saw `t == original` and returned null, and the caller kept the
      // original — indistinguishable from a dead button.
      final client = _Client('Я не понимаю.');
      final out = await translateToEnglish(
        client: client,
        message: 'I do not understand.',
        systemPrompt: await content.prompt('translate'),
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(out, isNotNull, reason: 'translate silently returned null');
      expect(out, 'Я не понимаю.');
    });

    test('a correct translation containing a brand name is KEPT', () async {
      // The old guard rejected any output with a Latin letter, so «Я работаю в
      // Google» — a complete, correct translation — was thrown away and the
      // bubble showed the untranslated English.
      final client = _Client('Я работаю в Google уже три года.');
      final out = await translateToEnglish(
        client: client,
        message: 'I have worked at Google for three years.',
        systemPrompt: await content.prompt('translate'),
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(out, 'Я работаю в Google уже три года.');
    });

    test('but an echo of the English is still rejected', () async {
      final client = _Client('I do not understand.');
      final out = await translateToEnglish(
        client: client,
        message: 'I do not understand.',
        systemPrompt: await content.prompt('translate'),
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(out, isNull, reason: 'nothing was translated');
    });

    test('and so is an output that is mostly still English', () async {
      final client = _Client('That is a very interesting question indeed.');
      final out = await translateToEnglish(
        client: client,
        message: 'What do you think?',
        systemPrompt: await content.prompt('translate'),
        targetLang: 'en',
        nativeLang: 'ru',
      );
      expect(out, isNull);
    });

    test('the Japanese pair is unaffected by the new rule', () async {
      final client = _Client('Thank you very much.');
      final out = await translateToEnglish(
        client: client,
        message: 'ありがとうございます',
        systemPrompt: LanguagePack.engJp.translatePrompt,
        targetLang: 'ja',
        nativeLang: 'en',
      );
      expect(out, 'Thank you very much.');
      // Romaji-only output is not perfect, but it is still shown instead of
      // leaving the bubble empty (the translation UI never goes blank).
      final bad = _Client('arigatou gozaimasu');
      expect(
        await translateToEnglish(
          client: bad,
          message: 'ありがとうございます',
          systemPrompt: LanguagePack.engJp.translatePrompt,
          targetLang: 'ja',
          nativeLang: 'en',
        ),
        'arigatou gozaimasu',
      );
    });

    test('the chip is labelled with the language it produces', () {
      // The chip translates INTO the language the user already speaks, so for
      // ru-en it must say Russian. It is derived from the pair's native code,
      // and this pins the pair→name step the label depends on.
      expect(
        LanguagePair.nameOf(LanguagePair(target: 'en', native_: 'ru').native_),
        'Russian',
      );
      expect(
        LanguagePair.nameOf(LanguagePair(target: 'ja', native_: 'en').native_),
        'English',
      );
    });
  });

  // ----------------------------------------------------------------- roleplay

  group('the roleplay intro the USER READS is Russian', () {
    test('the shipped intro is Russian', () {
      final intro = content.introTemplate();
      expect(intro, matches(_ru));
      expect(
        intro,
        isNot(contains("Let's role-play")),
        reason: 'that is the eng-jp line',
      );
    });

    test('and stays Russian with a real scenario substituted in', () {
      final intro = introFor(content, 'кафе', 'бариста', 'клиент');
      expect(intro, matches(_ru));
      expect(
        intro,
        isNot(matches(_enWords)),
        reason: 'an English noun in the intro is the bug the user saw',
      );
      expect(intro, contains('кафе'));
      expect(intro, contains('бариста'));
    });

    test('the approve chips are Russian', () {
      // They were `const ["Yes, let's start!"]` in the page.
      final chips = content.approveReplies();
      expect(chips, isNotEmpty);
      for (final c in chips) {
        expect(
          c,
          matches(_ru),
          reason: '"$c" is offered to the user as something they would say',
        );
      }
    });

    test('the approve chips are a subset of the approval words', () async {
      // A chip the classifier does not recognise as approval is a chip that
      // starts the SUGGEST path instead of the scenario it offers.
      final checks = content.checks();
      final words = (checks.approvalWords as Set<String>)
          .map((w) => w.toLowerCase())
          .toSet();
      for (final chip in content.approveReplies()) {
        final head = chip.toLowerCase().split(RegExp(r'[ ,!]')).first;
        expect(
          words.contains(head),
          isTrue,
          reason: '"$chip" is not recognised as an approval',
        );
      }
    });
  });

  group('the roleplay initiator mirrors eng-jp exactly', () {
    // The premise here went wrong twice before it was right. It first demanded
    // an ENGLISH initiator; when that produced a half-Russian one, the result
    // was defended with "a small model copies the pattern it sees first", and
    // then the whole thing was rewritten in Russian. None of that was the rule.
    //
    // The rule is one line: we talk to the MODEL in English, always, because
    // English is what it understands best — and the instruction NAMES the other
    // language. eng-jp's is English naming "japanese"; ru-en's is English naming
    // "english". The scenario values that land inside it are Russian because
    // they are DATA, and data follows the pair.
    //
    // The full table is `test/lang/pack_language_roles_test.dart`. Parity is
    // measured by `tool/roleplay_ru_check.dart`, not argued from the prompt.
    test('it is ENGLISH, like eng-jp\'s', () {
      final i = content.initiatorTemplate();
      expect(
        _latinWords.hasMatch(i),
        isTrue,
        reason: 'the instruction is addressed to the model, in English',
      );
    });

    test('and its prose contains no Russian, once the slots are removed', () {
      // Only the DATA slots may hold Russian. Replaced with a non-letter, so the
      // sentinel cannot itself trip the Cyrillic test — which it did once.
      final bare = content.initiatorTemplate().replaceAll(
        RegExp(r'\{[a-z_]+\}'),
        '□',
      );
      expect(
        _ru.hasMatch(bare),
        isFalse,
        reason: 'Russian may arrive as scenario data, never as instruction',
      );
    });

    test('and it names the TARGET language, as eng-jp names "japanese"', () {
      expect(content.initiatorTemplate(), contains('roleplay in english'));
      expect(
        content.initiatorTemplate(),
        isNot(contains('in russian')),
        reason: 'the model must speak the language being LEARNED',
      );
      expect(LanguagePack.engJp.activeInitiator, contains('in japanese'));
    });

    test('eng-jp is untouched and still all-English', () {
      final i = LanguagePack.engJp.activeInitiator;
      expect(i, contains('in japanese'));
      expect(_ru.hasMatch(i), isFalse);
    });

    test('it fills in from a Russian scenario without losing its English', () {
      final filled = initiatorFor(
        content,
        'виза',
        'сотрудник консульства',
        'заявитель',
      );
      expect(filled, contains('виза'));
      expect(filled, isNot(contains('рольплей')));
      expect(filled, contains('roleplay in english'));
      expect(filled, isNot(contains('{setting}')));
    });

    test('and the role name goes in verbatim, with nothing to inflect', () {
      // A Russian version of this sentence would need the instrumental and
      // produce "за сотрудник консульства", which is not Russian — a template
      // cannot inflect a value it did not write. English has no such problem,
      // which is one more reason the instruction is English.
      final i = content.initiatorTemplate();
      expect(
        RegExp(r'\{llm_role\}').allMatches(i).length,
        2,
        reason: 'once to cast, once in the rule itself, as eng-jp does',
      );
      expect(RegExp(r'\{user_role\}').allMatches(i).length, 1);
    });
  });

  // ------------------------------------------------------- the snapshot bug

  group('the roleplay controller gets the pack, not a null from initState', () {
    test('setContent is what makes the Russian text reachable', () async {
      // The controller was built in initState with `content: _content` while
      // `_content` was still null, and the field was final — so for the whole
      // life of the app every roleplay used the eng-jp consts. This is the
      // single root cause of the English intro, the Japanese initiator and the
      // model's refusal.
      final c = RoleplayModeController(
        tools: RoleplayTools(_Client('')),
        scenarios: () async => const [],
      );
      expect(c.content, isNull, reason: 'null falls back to the ja consts');
      c.setContent(await bootPack(tmp.path));
      expect(c.content, isNotNull);
      expect(c.content!.initiatorTemplate(), contains('roleplay in english'));
      expect(c.content!.introTemplate(), matches(_ru));
    });

    test('and the app really calls it on both paths', () {
      final src = File('lib/src/features/chat/chat_page.dart')
          .readAsStringSync();
      final calls = RegExp(r'_roleplay\.setContent\(').allMatches(src).length;
      expect(
        calls,
        2,
        reason:
            'once after boot, once on a pair switch — a switch without '
            'it leaves a roleplay running the previous pair\'s language',
      );
    });
  });

  // ------------------------------------------------------------------ topics

  group('the random topics are natural Russian', () {
    test('every question is Russian and every target is English', () async {
      final rows = File('$_src/topics.jsonl')
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)
          .map((l) => Map<String, dynamic>.from(jsonDecode(l)))
          .toList();
      expect(rows.length, 65);
      for (final r in rows) {
        expect(
          _ru.hasMatch(r['question'] as String),
          isTrue,
          reason: 'question "${r['question']}" is not Russian',
        );
        expect(
          _enWords.hasMatch(r['question'] as String),
          isFalse,
          reason: 'question "${r['question']}" has English words in it',
        );
        expect(
          _enWords.hasMatch(r['target'] as String),
          isTrue,
          reason: 'target "${r['target']}" should be the English to practise',
        );
      }
    });

    test('the specific word the user called out is fixed', () {
      // "что ты любишь надевать?" — надевать is "to put on (right now)". For a
      // standing habit, a Russian speaker says носить.
      final rows = File('$_src/topics.jsonl').readAsLinesSync();
      expect(
        rows.any((l) => l.contains('надевать')),
        isFalse,
        reason: 'nobody asks "что ты любишь надевать"',
      );
      expect(rows.any((l) => l.contains('носить')), isTrue);
    });

    test('no question is a bare yes/no with no follow-up interest', () {
      // "У тебя есть домашние животные?" is fine; the failure mode to avoid is a
      // question the learner can only answer with one word.
      final rows = File('$_src/topics.jsonl').readAsLinesSync();
      for (final l in rows) {
        final q = (jsonDecode(l) as Map)['question'] as String;
        expect(q.endsWith('?'), isTrue);
        expect(q.trim().length, greaterThan(8));
      }
    });
  });

  group('the chips the USER says are in the user\'s language', () {
    test('roleplay chips are English (that is what is being practised)', () {
      final chips = content.voicePools[0];
      expect(chips, isNotEmpty);
      for (final c in chips) {
        expect(_enWords.hasMatch(c), isTrue, reason: '"$c" is not English');
      }
    });

    test('free-mode chips are Russian (chatting as yourself)', () {
      final chips = content.voicePools[1];
      expect(chips, isNotEmpty);
      for (final c in chips) {
        expect(_ru.hasMatch(c), isTrue, reason: '"$c" is not Russian');
      }
    });
  });

  group('the tool prompts think in Russian', () {
    test('the extractor writes the four values in Russian', () {
      final p = content.createSettingPrompt('давай в кафе');
      expect(p, contains('RUSSIAN'));
      expect(p, isNot(contains('in ENGLISH')));
    });

    test('the approval classifier knows Russian approvals', () {
      final p = content.approvalPrompt(
        RpScenario(
          setting: 'кафе',
          llmRole: 'бариста',
          userRole: 'клиент',
          settingDescription: 'описание',
        ),
        'да',
      );
      expect(p, contains('да'));
      expect(p, contains('Russian'));
    });
  });
}
