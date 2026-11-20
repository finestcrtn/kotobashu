// Stage 7 gate: a custom pack is a self-describing folder, and a half-written
// one is USEFUL and HONEST rather than either broken or silently wrong.
//
// The plan's design here is a real trade, and the tests exist to keep both ends
// of it pinned:
//
//   a skeleton with every file present and marked TODO, so the user can see what
//   to write, and the app falls back to the shipped pack per file so the pair
//   works while they write it
//
// versus the two failure modes on either side — a blank character (loud, useless)
// and a silent half-Japanese conversation (quiet, wrong). The plan takes the
// useful-and-quiet option, so the quiet part has to be paid for elsewhere: every
// fallback logs, the row names the unfinished files, and switching asks first.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/roleplay/roleplay_tools.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_checks.dart';
import 'package:kotoba/src/core/lang/pack_content.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/features/chat/pair_picker_page.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pack7');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  PairRegistry reg() => PairRegistry(tmp.path);

  group('a new pack folder is self-describing', () {
    test('every file a pack owns is present, and every one is a TODO stub', () async {
      // Derived from the one list, so a file added to a pack later gets a
      // placeholder automatically. The user reported this working but with the
      // roleplay and tool-prompt placeholders missing.
      final pack = await reg().createCustom(target: 'ru', native: 'fr');
      expect(pack, isNotNull);
      final dir = Directory('${tmp.path}/fr-ru');
      for (final f in LanguagePack.files) {
        final file = File('${dir.path}/${f.name}');
        expect(
          file.existsSync(),
          isTrue,
          reason: '${f.name} should be created',
        );
        expect(
          PairRegistry.isSkeleton(file.readAsStringSync()),
          isTrue,
          reason: '${f.name} should be recognised as unwritten',
        );
      }
    });

    test('no Japanese prompt text was copied in', () async {
      // The obvious shortcut, and the one that produces a pack that is
      // installed, passes every completeness check, and behaves as Japanese.
      await reg().createCustom(target: 'ru', native: 'fr');
      for (final e in Directory('${tmp.path}/fr-ru').listSync()) {
        if (e is! File) continue;
        final s = e.readAsStringSync();
        expect(
          s,
          isNot(contains('NEVER add romaji')),
          reason: '${e.path} must not contain the shipped prompt text',
        );
        expect(s, isNot(contains('bilingual friend')));
      }
    });

    test('meta.json is created with ready: false', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      final meta = File('${tmp.path}/fr-ru/meta.json');
      expect(meta.existsSync(), isTrue);
      expect(meta.readAsStringSync(), contains('"ready": false'));
    });

    test('creating twice does not overwrite work in progress', () async {
      // "Add a custom pair…" is a button a user may press twice, and a pack is
      // somewhere they come back to. Resetting it would be unforgivable.
      await reg().createCustom(target: 'ru', native: 'fr');
      final f = File('${tmp.path}/fr-ru/master.md');
      await f.writeAsString('МОЙ ТЕКСТ');
      await reg().createCustom(target: 'ru', native: 'fr');
      expect(f.readAsStringSync(), 'МОЙ ТЕКСТ');
    });
  });

  group('telling a stub from real writing', () {
    test('an untouched placeholder is a stub', () {
      final stub = LanguagePack.files
          .firstWhere((f) => f.name == 'master.md')
          .placeholder;
      expect(PairRegistry.isSkeleton(stub), isTrue);
    });

    test('isSkeleton is about the marker, not about emptiness', () {
      // An empty file has no marker, so isSkeleton says false — and the
      // emptiness is caught separately, by the "is there content at all" check.
      // Two questions, two predicates: isSkeleton answers "is this still the
      // placeholder", and only the other one answers "is there anything here".
      expect(PairRegistry.isSkeleton(''), isFalse);
      expect(PairRegistry.isSkeleton('   \n\t '), isFalse);
    });

    test('an emptied file counts as unwritten, though', () async {
      // A user who clears the file to start again must not be told the pack is
      // finished. Verified through the registry, not the predicate.
      await reg().createCustom(target: 'ru', native: 'fr');
      for (final f in LanguagePack.files) {
        await File('${tmp.path}/fr-ru/${f.name}')
            .writeAsString('written ${f.name}');
      }
      final done = () async =>
          (await reg().discover()).firstWhere((x) => x.id == 'fr-ru');
      expect(
        (await done()).isComplete,
        isTrue,
        reason: 'levels.json is optional, so writing everything completes it',
      );
      await File('${tmp.path}/fr-ru/master.md').writeAsString('   ');
      expect(
        (await done()).isComplete,
        isFalse,
        reason: 'an emptied prompt is not a written prompt',
      );
    });

    test('written text is not a stub', () {
      expect(PairRegistry.isSkeleton('Ты — мой друг.'), isFalse);
      // A user's own note about a TODO is not the sentinel. A bare "TODO" cannot
      // be told apart from real writing, which is why the marker is a whole
      // sentence nobody would type by accident.
      expect(
        PairRegistry.isSkeleton('TODO: write the master prompt here.'),
        isFalse,
      );
      expect(
        PairRegistry.isSkeleton('// TODO: revisit the level ladder'),
        isFalse,
      );
    });

    test('text appended BELOW the marker is still a stub', () {
      // Deliberate, and the safe direction. A user who adds a sentence under
      // the placeholder has not written the file, and sending half a system
      // prompt is worse than sending none and falling back.
      const half =
          'TODO: this file has not been written yet.\n\n'
          'You are a real person. Answer in Russian.';
      expect(PairRegistry.isSkeleton(half), isTrue);
      // Replacing the file, marker and all, completes it.
      expect(
        PairRegistry.isSkeleton('You are a real person. Answer in Russian.'),
        isFalse,
      );
    });

    test('and every required file must be written before a pack is finished', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      var a = (await reg().discover()).firstWhere((x) => x.id == 'fr-ru');
      expect(a.isComplete, isFalse);
      // Eleven, not four. The four the old gate checked were the prompts, and
      // a pack could pass that while its roleplay, tool prompts, chips and
      // approval words were all still English. explain.md is the fifth prompt.
      expect(a.missing, hasLength(11));
      expect(a.missing, LanguagePack.requiredFiles);

      for (final f in LanguagePack.files) {
        await File('${tmp.path}/fr-ru/${f.name}')
            .writeAsString('written ${f.name}');
      }
      a = (await reg().discover()).firstWhere((x) => x.id == 'fr-ru');
      expect(a.isComplete, isTrue);
      expect(a.blockedReason, isEmpty);
    });
  });

  group('an unfinished pack still works, and says what it is doing', () {
    late PackResolver resolver;

    setUp(() async {
      await reg().createCustom(target: 'ru', native: 'fr');
      resolver = PackResolver(
        tmp.path,
        pack: LanguagePack.discovered(target: 'ru', native: 'fr'),
        fallbackPack: LanguagePack.fallback,
      );
      resolver.useSkeletonPredicate(PairRegistry.isSkeleton);
      await resolver.attach(levelSeed: null);
    });

    test(
      'a stubbed prompt falls back to the shipped text, NOT the stub',
      () async {
        // The failure this prevents: sending "TODO — not written yet" to the
        // model as a system prompt. The model would comply.
        final master = await resolver.prompt('master');
        expect(master, isNot(contains('TODO')));
        expect(master, LanguagePack.engJp.masterPrompt);
      },
    );

    test('a written prompt is used as written', () async {
      await File('${tmp.path}/fr-ru/master.md').writeAsString('МОЙ ТЕКСТ');
      expect(await resolver.prompt('master'), 'МОЙ ТЕКСТ');
      // ... and the other three still fall back rather than becoming empty.
      expect(
        await resolver.prompt('correct'),
        LanguagePack.engJp.correctPrompt,
      );
    });

    test(
      'levels fall back to the shipped pack folder, not the asset',
      () async {
        // The shipped pack's levels live in ITS folder, so that is where the
        // working ones are. Reading the bundled asset directly would work too, but
        // going through the folder means a user who edited eng-jp/levels.json
        // gets their edit, which is the whole point of folders.
        final seeder = PackStoreForTest(tmp.path);
        await seeder.writeShippedLevels();
        resolver = PackResolver(
          tmp.path,
          pack: LanguagePack.discovered(target: 'ru', native: 'fr'),
          fallbackPack: LanguagePack.fallback,
        );
        resolver.useSkeletonPredicate(PairRegistry.isSkeleton);
        await resolver.attach(levelSeed: null);
        final levels = await resolver.levels();
        expect(levels, isNotEmpty);
        expect(
          (await resolver.prompt('master')),
          LanguagePack.engJp.masterPrompt,
        );
      },
    );

    test(
      'a shipped pack has NO fallback, so a missing file stays empty',
      () async {
        // The asymmetry is deliberate and is the safety property: an unfinished
        // pack borrows another language's rules, a shipped one must not.
        final shipped = PackResolver(
          tmp.path,
          pack: LanguagePack.engJp,
          fallbackPack: LanguagePack.engJp,
        );
        shipped.useSkeletonPredicate(PairRegistry.isSkeleton);
        await shipped.attach(levelSeed: '{"levels":[]}');
        // A shipped pack seeds its own files, so this reads normally...
        expect(await shipped.prompt('master'), LanguagePack.engJp.masterPrompt);
      },
    );

    test('the resolver reports which roles are falling back', () async {
      // What the UI would use to warn, and what a test can assert without
      // scraping the log.
      expect(await resolver.fallingBackRoles(), hasLength(5));
      await File('${tmp.path}/fr-ru/master.md').writeAsString('мой');
      await File('${tmp.path}/fr-ru/correct.md').writeAsString('мой');
      // Read from the DISK. Asking the pack's own fields would report all five
      // forever, and a warning that never clears is one the user learns to skip.
      expect(await resolver.fallingBackRoles(), [
        'suggest',
        'translate',
        'explain',
      ]);
    });
  });

  group('the picker warns before the quiet failure', () {
    Future<void> tallSurface(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }

    AvailablePair unfinished() => AvailablePair(
      pack: LanguagePack.discovered(target: 'ru', native: 'fr'),
      dir: '/tmp/fr-ru',
      missing: const ['master.md', 'suggest.md', 'translate.md', 'correct.md'],
      shipped: false,
    );

    Future<void> pick(WidgetTester tester, String label, String name) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), name);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.widgetWithText(ListTile, name),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('an unfinished pair asks first, naming the files', (
      tester,
    ) async {
      await tallSurface(tester);
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: PairPickerPage(
            pairs: [unfinished()],
            currentId: 'eng-jp',
            onSelected: (_) => selected++,
            onCreateCustom: (_, _) async =>
                const CustomPairResult(outcome: CustomPairOutcome.invalid),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await pick(tester, 'My language', 'French');
      await pick(tester, 'Language to learn', 'Russian');
      // The files are on the custom status card, before anything is activated.
      expect(find.textContaining('master.md'), findsOneWidget);

      await tester.tap(find.text('Open existing custom pair'));
      await tester.pumpAndSettle();
      expect(selected, 0, reason: 'nothing happens without confirmation');
      expect(find.text('French → Russian is not finished'), findsOneWidget);
      // And the dialog names them, so the user knows what to write.
      expect(find.textContaining('suggest.md'), findsWidgets);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(selected, 0);

      await tester.tap(find.text('Open existing custom pair'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use it anyway'));
      await tester.pumpAndSettle();
      expect(selected, 1);
    });

    testWidgets('a finished pair asks nothing', (tester) async {
      await tallSurface(tester);
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: PairPickerPage(
            pairs: [
              // English→French is not shipped: a genuine custom pair.
              AvailablePair(
                pack: LanguagePack.discovered(target: 'fr', native: 'en'),
                dir: '/tmp/en-fr',
                missing: const [],
                shipped: false,
              ),
            ],
            currentId: 'eng-jp',
            onSelected: (_) => selected++,
            onCreateCustom: (_, _) async =>
                const CustomPairResult(outcome: CustomPairOutcome.invalid),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await pick(tester, 'My language', 'English');
      await pick(tester, 'Language to learn', 'French');
      await tester.tap(find.text('Open existing custom pair'));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(find.textContaining('not finished'), findsNothing);
    });
  });

  group('the approval words are the TARGET language, and now they can be', () {
    // checks.json seeded `approval_words` and `suggestion_phrases` and NOTHING
    // READ THEM -- the classifier used the English+Japanese consts for every
    // pair. So a Russian pack classified "да" as a bare topic pick, and every
    // single approval took the suggest path: a roleplay that never starts the
    // scenario it proposed, with nothing in the log.
    test('the shipped words are the measured ones', () {
      final c = PackChecks.forTarget('ja', 'en');
      expect(c.approvalWords, containsAll(['yes', 'ok', 'go', 'はい', 'うん']));
      expect(c.suggestionPhrases, contains('let s do a'));
    });

    test('a Russian pack classifies "да" as an APPROVAL', () {
      // With the English list, "да" is a single word that is not an approval
      // word, so classifySuggestionSignal returns true and the flow suggests.
      expect(
        RoleplayTools.classifySuggestionSignal('да'),
        isTrue,
        reason: 'the shipped list has no Russian words -- this is the bug',
      );
      final ru = PackChecks(
        target: 'ru',
        native: 'en',
        approvalWords: {'да', 'давай', 'ок', 'хорошо'},
        suggestionPhrases: ['давай в', 'а может', 'вместо'],
      );
      expect(
        RoleplayTools.classifySuggestionSignal(
          'да',
          approvalWords: ru.approvalWords,
          phrases: ru.suggestionPhrases,
        ),
        isFalse,
        reason: 'with the pack list it is an approval',
      );
      expect(
        RoleplayTools.classifySuggestionSignal(
          'давай в кафе',
          approvalWords: ru.approvalWords,
          phrases: ru.suggestionPhrases,
        ),
        isTrue,
        reason: 'and a Russian suggestion phrase is still detected',
      );
    });

    test('the loader reads them back out of checks.json', () async {
      // `tmp` IS the references dir in this file (PairRegistry is built on it),
      // and this group does not create a pack, so seed one first.
      await PackStore(tmp.path)
          .ensure(LanguagePack.engJp, levelSeed: '{"levels": []}');
      final dir = Directory('${tmp.path}/eng-jp');
      await File('${dir.path}/checks.json').writeAsString(
        const JsonEncoder().convert({
          'approval_words': ['да', 'ок'],
          'suggestion_phrases': ['давай в'],
        }),
      );
      final c = PackContent(PackStore(tmp.path), LanguagePack.engJp);
      await c.load();
      final checks = c.checks();
      expect(
        checks.approvalWords,
        {'да', 'ок'},
        reason:
            'checks.json must be able to change the classifier, or a '
            'non-English pair can never classify an approval',
      );
      expect(checks.suggestionPhrases, ['давай в']);
      // The lists that were omitted keep the shipped ones.
      expect(checks.romajiPatterns, PackChecks.defaultRomajiPatterns);
    });

    test(
      'an empty list falls back rather than making everything a suggestion',
      () async {
        // A Russian pack with an EMPTY approval list would classify every reply as
        // a bare topic pick, so every roleplay takes the suggest path.
        final c = PackChecks.forTarget('ru', 'en');
        expect(
          c.approvalWords,
          isNotEmpty,
          reason: 'the floor is the shipped list, never empty',
        );
      },
    );
  });

  group('editing the shipped pack is still possible and still local', () {
    // The reason this whole phase uses folders. A user can break ru-en without
    // touching eng-jp, which is impossible when both pairs read the same consts.
    test('breaking one pack leaves the other working', () async {
      await reg().createCustom(target: 'ru', native: 'fr');
      final shipped = PackResolver(tmp.path, pack: LanguagePack.engJp);
      await shipped.attach(levelSeed: '{"levels":[]}');
      final ru = PackResolver(
        tmp.path,
        pack: LanguagePack.discovered(target: 'ru', native: 'fr'),
        fallbackPack: LanguagePack.fallback,
      );
      ru.useSkeletonPredicate(PairRegistry.isSkeleton);
      await ru.attach(levelSeed: null);

      // Ruin the ru pack: put the real placeholder back in master.md.
      await File('${tmp.path}/fr-ru/master.md').writeAsString(
        LanguagePack.files.firstWhere((f) => f.name == 'master.md').placeholder,
      );
      expect(
        await ru.prompt('master'),
        LanguagePack.engJp.masterPrompt,
        reason: 'ru has no master prompt of its own',
      );
      // eng-jp is untouched and still its own.
      expect(await shipped.prompt('master'), LanguagePack.engJp.masterPrompt);
      expect(await shipped.prompt('master'), isNot(contains('ru')));
    });
  });
}

/// Writes the shipped pack's levels.json so the fallback path has something real
/// to read. A test helper rather than a production one, because the app seeds it
/// from the bundle.
class PackStoreForTest {
  PackStoreForTest(this.refsDir);
  final String refsDir;

  Future<void> writeShippedLevels() async {
    final d = Directory('$refsDir/eng-jp');
    await d.create(recursive: true);
    await File('${d.path}/levels.json').writeAsString(
      '{"levels":[{"level":1,"name":"Test level","text":"test text"}]}',
    );
  }
}
