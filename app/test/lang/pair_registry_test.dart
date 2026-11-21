// Stage 6b gate: the picker offers only pairs that can actually run.
//
// The property under test is the one the plan called out — "a pair with an
// incomplete folder shows as incomplete BEFORE it is selectable". It is the
// whole safety property of this stage. A half-written pack that CAN be selected
// produces a session with no system prompt, where the model is nobody in
// particular: no personality, no reply format, no language rules, and no error
// anywhere. It looks like a working app having a bad day.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/lang/language_pack.dart';
import 'package:kotoba/src/core/lang/pack_resolver.dart';
import 'package:kotoba/src/core/lang/pack_store.dart';
import 'package:kotoba/src/core/lang/pair_registry.dart';
import 'package:kotoba/src/features/chat/pair_picker_page.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pair_registry');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  PairRegistry reg() => PairRegistry(tmp.path);

  Future<void> writePrompt(
    String pair,
    String file, [
    String body = 'PROMPT',
  ]) async {
    final f = File('${tmp.path}/$pair/$file');
    await f.parent.create(recursive: true);
    await f.writeAsString(body);
  }

  /// Writes real content for every required file, so a test can then blank ONE
  /// and see that it alone blocks selection.
  ///
  /// Under the old gate only the four prompts counted, so a test written this way
  /// would have passed while the pack was wrongly considered complete — which is
  /// the bug the user reported.
  Future<void> writeAllRequired(
    String pair, {
    List<String> skip = const [],
  }) async {
    for (final n in LanguagePack.requiredFiles) {
      if (skip.contains(n)) continue;
      await writePrompt(pair, n, 'written: $n');
    }
  }

  group('a fresh install offers the shipped pair', () {
    test('discover finds it even with no folder on disk yet', () async {
      final found = await reg().discover();
      expect(found.map((a) => a.id), contains('eng-jp'));
      final ja = found.firstWhere((a) => a.id == 'eng-jp');
      expect(ja.shipped, isTrue);
      // A shipped pack is never blocked: its text is in Dart, so a missing
      // folder is a cache miss, not a broken pack.
      expect(
        ja.isComplete,
        isTrue,
        reason: 'a shipped pack must never be unselectable',
      );
    });

    test('resolve maps every id the app might have stored', () {
      expect(PairRegistry.resolve(null).id, 'eng-jp');
      expect(PairRegistry.resolve('').id, 'eng-jp');
      expect(PairRegistry.resolve('eng-jp').id, 'eng-jp');
      // ru-en is SHIPPED as of Stage 8, so it resolves to the shipped pack -- not
      // to a discovered one. Getting this wrong would give the user a pack with
      // no content in it, silently falling back to English for everything.
      final ru = PairRegistry.resolve('ru-en');
      expect(ru.id, 'ru-en');
      expect(ru.target, 'en', reason: 'a Russian speaker LEARNS English');
      expect(ru.native, 'ru');
      expect(ru.shipped, isTrue);
      // A pair that is genuinely not shipped still becomes a discovered one.
      final fr = PairRegistry.resolve('fr-ru');
      expect(fr.shipped, isFalse);
    });

    test('a nonsense stored id falls back rather than leaving no prompts', () {
      for (final bad in ['klingon', 'xx-yy', 'ja', 'ja-ja', '../etc', 'en-']) {
        final p = PairRegistry.resolve(bad);
        expect(p.id, 'eng-jp', reason: 'id "$bad" should fall back');
      }
    });
  });

  group('an incomplete pack is offered but NOT selectable', () {
    test('an empty folder is missing EVERY required file', () async {
      // 'fr-ru' rather than 'ru-en': ru-en is now SHIPPED, and a shipped pack is
      // never "incomplete" because its content is in the bundle.
      await Directory('${tmp.path}/fr-ru').create();
      final found = await reg().discover();
      final ru = found.firstWhere((a) => a.id == 'fr-ru');
      expect(ru.isComplete, isFalse);
      expect(ru.missing, LanguagePack.requiredFiles);
      // Not just the four prompts: the roleplay and tool files count too, and
      // that is the half that was wrong.
      expect(ru.missing, contains('roleplay.json'));
      expect(ru.missing, contains('tool-prompts.json'));
      expect(ru.missing, contains('checks.json'));
      expect(ru.blockedReason, contains('master.md'));
    });

    test(
      'a partly-filled folder is still incomplete, and says what is left',
      () async {
        await writeAllRequired(
          'fr-ru',
          skip: ['roleplay.json', 'tool-prompts.json', 'user-voice.json'],
        );
        final ru = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
        expect(ru.isComplete, isFalse);
        expect(ru.missing, [
          'roleplay.json',
          'tool-prompts.json',
          'user-voice.json',
        ]);
        expect(
          ru.blockedReason,
          isNot(contains('master.md')),
          reason: 'a written file must stop being listed as missing',
        );
      },
    );

    test('an EMPTY file counts as missing', () async {
      // Whitespace-only is the shape an editor saves an untouched new file in, so
      // a size check alone would let it through.
      await writeAllRequired('fr-ru', skip: ['checks.json']);
      await writePrompt('fr-ru', 'checks.json', '   \n\t ');
      final ru = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(ru.missing, ['checks.json']);
    });

    test('every required file present makes it selectable', () async {
      await writeAllRequired('fr-ru');
      final ru = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(ru.isComplete, isTrue);
      expect(ru.missing, isEmpty);
      expect(ru.blockedReason, isEmpty);
    });

    test('levels.json is NOT required', () async {
      // A missing level costs one sentence of context. A missing master prompt,
      // roleplay text or approval-word list costs the wrong language, which is
      // why the threshold is exactly here.
      await writeAllRequired('fr-ru');
      final ru = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(ru.isComplete, isTrue);
      expect(File('${tmp.path}/fr-ru/levels.json').existsSync(), isFalse);
    });
  });

  group('discovery is narrow on purpose', () {
    test('a directory that is not <target>-<native> is ignored', () async {
      for (final d in [
        'notes',
        'backup',
        'eng',
        'ru',
        'ru-en-extra',
        'scratch',
      ]) {
        await Directory('${tmp.path}/$d').create();
      }
      final ids = (await reg().discover()).map((a) => a.id);
      expect(ids, isNot(contains('notes')));
      expect(ids, isNot(contains('backup')));
      expect(ids, isNot(contains('ru')));
      expect(ids, isNot(contains('ru-en-extra')));
      // Only the SHIPPED pairs remain -- and 'ru' above is not one of them, while
      // 'ru-en' is, which is the distinction the folder-name format relies on.
      expect(ids, LanguagePack.all.map((p) => p.id));
    });

    test('an unknown language code is not a pack', () async {
      // A code the script check does not know would make every utterance fail
      // validation, so the folder is not offered at all.
      await Directory('${tmp.path}/klingon-en').create();
      expect(
        (await reg().discover()).map((a) => a.id),
        LanguagePack.all.map((p) => p.id),
      );
    });

    test('a same-language folder is not a pack', () async {
      await Directory('${tmp.path}/ru-ru').create();
      expect(
        (await reg().discover()).map((a) => a.id),
        LanguagePack.all.map((p) => p.id),
      );
    });

    test('a loose FILE is not a pack', () async {
      await File('${tmp.path}/fr-ru').writeAsString('not a directory');
      expect(
        (await reg().discover()).map((a) => a.id),
        LanguagePack.all.map((p) => p.id),
      );
    });

    test(
      'the shipped pair is not listed twice when its folder exists',
      () async {
        await writePrompt(
          'eng-jp',
          'master.md',
          LanguagePack.engJp.masterPrompt,
        );
        await Directory('${tmp.path}/eng-jp').create();
        final ids = (await reg().discover()).map((a) => a.id).toList();
        expect(ids.where((i) => i == 'eng-jp'), hasLength(1));
        // And the same for the other shipped pack, which is the case that actually
        // happens once a user selects ru-en and its folder exists.
        await Directory('${tmp.path}/fr-ru').create();
        final again = (await reg().discover()).map((a) => a.id).toList();
        expect(again.where((i) => i == 'ru-en'), hasLength(1));
      },
    );

    test(
      'the codes are lowercased so RU-EN and ru-en are the same pack',
      () async {
        await Directory('${tmp.path}/FR-RU').create();
        // 'FR-RU' is native French, learning Russian.
        final fr = (await reg().discover()).firstWhere((a) => a.native == 'fr');
        expect(
          fr.id,
          'fr-ru',
          reason: 'the id is derived from the folder name, lowercased',
        );
      },
    );
  });

  group('creating a custom pack', () {
    test('creates a placeholder for EVERY file the pack owns', () async {
      // The user found this working but incomplete: the seeding list had grown to
      // eleven files and the placeholder list had stayed at seven. Both now come
      // from one list, so they cannot drift again.
      // Native French, learning Russian -> folder 'fr-ru'. Deliberately not a
      // shipped pair: this test is about the files that get written, and the
      // shipped one is answered by refusing (pinned separately below).
      final result = await reg().createCustom(target: 'ru', native: 'fr');
      expect(result.outcome, CustomPairOutcome.created);
      expect(result.pack!.id, 'fr-ru');
      expect(result.pack!.shipped, isFalse);
      final dir = Directory('${tmp.path}/fr-ru');
      final files = dir
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .toSet();
      expect(files, containsAll(LanguagePack.files.map((f) => f.name)));
      expect(files, contains(PackMeta.metaFileName));
      for (final f in LanguagePack.files) {
        expect(
          PairRegistry.isSkeleton(
            File('${dir.path}/${f.name}').readAsStringSync(),
          ),
          isTrue,
          reason: '${f.name} should be a TODO placeholder',
        );
      }
      expect(
        File('${dir.path}/meta.json').readAsStringSync(),
        contains('"ready": false'),
      );
    });

    test('NO Japanese prompt text is copied in', () async {
      // The obvious shortcut, and the one that produces a pack which is
      // installed, complete by every check, and behaves as Japanese.
      await reg().createCustom(target: 'ru', native: 'fr');
      for (final e in Directory('${tmp.path}/fr-ru').listSync()) {
        if (e is! File) continue;
        final s = e.readAsStringSync();
        expect(s, isNot(contains('NEVER add romaji')), reason: e.path);
        expect(s, isNot(contains('bilingual friend')), reason: e.path);
      }
    });

    test('the new pack is immediately offered, as unfinished', () async {
      // fr-ru, not ru-en: ru-en is shipped as of Stage 8, and a shipped pack is
      // never incomplete because its content lives in the bundle.
      await reg().createCustom(target: 'ru', native: 'fr');
      final ru = (await reg().discover()).firstWhere((a) => a.id == 'fr-ru');
      expect(
        ru.isComplete,
        isFalse,
        reason: 'a folder of placeholders must not look finished',
      );
      expect(
        ru.missing,
        LanguagePack.requiredFiles,
        reason: 'all ten required files, not the four prompts',
      );
    });

    test('refuses a pair it cannot run', () async {
      final unknown = await reg().createCustom(target: 'klingon', native: 'en');
      expect(unknown.outcome, CustomPairOutcome.invalid);
      expect(unknown.pack, isNull);
      final same = await reg().createCustom(target: 'ru', native: 'ru');
      expect(same.outcome, CustomPairOutcome.invalid);
      expect(same.pack, isNull);
      expect(Directory('${tmp.path}/klingon-en').existsSync(), isFalse);
    });

    test('creating twice does not reset work in progress', () async {
      // "Add a custom pair…" is a button a user may press twice, and a pack is
      // somewhere they come back to. Resetting it would be unforgivable.
      await reg().createCustom(target: 'ru', native: 'fr');
      final f = File('${tmp.path}/fr-ru/master.md');
      await f.writeAsString('МОЙ ТЕКСТ');
      await reg().createCustom(target: 'ru', native: 'fr');
      expect(f.readAsStringSync(), 'МОЙ ТЕКСТ');
      // And meta.json is not reset either.
      expect(
        File('${tmp.path}/fr-ru/meta.json').readAsStringSync(),
        contains('"ready": false'),
      );
    });
  });

  group('a pack title reads native → target', () {
    test('and the shipped pack follows the same convention', () {
      // "English → Japanese" is what the user speaks and then what they are
      // learning, and the id follows the SAME order: 'eng-jp'. This said the id
      // was built from the pack's own fields "the other way round", and that
      // sentence is what licensed every custom pair to come out reversed.
      expect(LanguagePack.engJp.title, 'English → Japanese');
      expect(LanguagePack.engJp.id, 'eng-jp');
      // Target Russian, native English — so the title reads the way a person
      // says it: what they speak, then what they are learning.
      final ru = LanguagePack.discovered(target: 'ru', native: 'en');
      expect(ru.title, 'English → Russian');
      // Native first: this pair is 'en-ru', NOT the shipped 'ru-en', which is the
      // mirror and serves a different user. Collapsing the two is the bug.
      expect(ru.id, 'en-ru');
    });

    test('an unknown code renders as itself rather than blank', () {
      // Better a visible "→ qq" than an empty row with no explanation. Such a
      // pack cannot be selected anyway -- discovery rejects the code -- but the
      // title must not be the thing that fails.
      final odd = LanguagePack.discovered(target: 'qq', native: 'en');
      expect(odd.title, 'English → qq');
    });
  });

  group('a discovered pack has no shipped text to fall back on', () {
    test('and never seeds anything into the folder', () async {
      // The single most damaging thing this phase could do: overwrite a user's
      // prompts with empty strings because the pack "had no content to seed".
      final pack = LanguagePack.discovered(target: 'ru', native: 'en');
      expect(pack.isDiscovered, isTrue);
      expect(pack.shipped, isFalse);
      for (final f in [
        'master.md',
        'suggest.md',
        'translate.md',
        'correct.md',
        'levels.json',
        'topics.jsonl',
        'scenarios.jsonl',
      ]) {
        expect(pack.seedFor(f), isNull, reason: '$f must have no seed');
      }
      expect(pack.masterPrompt, isEmpty);
    });

    test('attaching a discovered pack writes nothing over existing files', () async {
      for (final f in [
        'master.md',
        'suggest.md',
        'translate.md',
        'correct.md',
      ]) {
        await writePrompt('fr-ru', f, 'MY TEXT $f');
      }
      // The store is what the app uses; go through it rather than the resolver
      // so the write path is the real one.
      final resolver = _resolver(tmp.path, 'fr-ru');
      await resolver.attach(levelSeed: null);
      expect(
        await File('${tmp.path}/fr-ru/master.md').readAsString(),
        'MY TEXT master.md',
        reason: 'a discovered pack must never write over a user file',
      );
    });
  });

  group('the picker UI', () {
    // The picker has two sections plus a guide; give it room so every control
    // is laid out and findable without scrolling. Must run inside testWidgets.
    Future<void> tallSurface(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }

    AvailablePair shipped() => AvailablePair(
      pack: LanguagePack.engJp,
      dir: '/tmp/eng-jp',
      missing: const [],
      shipped: true,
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

    Widget page({
      required List<AvailablePair> pairs,
      required String currentId,
      required ValueChanged<LanguagePack> onSelected,
      Future<CustomPairResult> Function(String, String)? onCreateCustom,
      Future<List<AvailablePair>> Function()? onPacksChanged,
      String? referencesDir,
    }) => MaterialApp(
      home: PairPickerPage(
        pairs: pairs,
        currentId: currentId,
        onSelected: onSelected,
        onCreateCustom: onCreateCustom ??
            ((_, _) async =>
                const CustomPairResult(outcome: CustomPairOutcome.invalid)),
        onPacksChanged: onPacksChanged,
        referencesDir: referencesDir,
      ),
    );

    testWidgets('built-in selectors only offer built-in languages', (
      tester,
    ) async {
      await tallSurface(tester);
      await tester.pumpWidget(
        page(pairs: [shipped()], currentId: 'eng-jp', onSelected: (_) {}),
      );
      // "I speak" is {en, ru} — Arabic is a custom-only language.
      await tester.tap(find.text('I speak'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Arabic'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('Russian'),
        ),
        findsOneWidget,
      );
      // Tap the barrier above the sheet to dismiss it.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Built-in targets for English now include Japanese, German, Spanish
      // and French. Dutch is deliberately NOT shipped, so it stays custom-only.
      await tester.tap(find.text('I am learning'));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      expect(
        find.descendant(of: sheet, matching: find.text('German')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Dutch')),
        findsNothing,
      );
    });

    testWidgets('picking a built-in native activates a complete pair too', (
      tester,
    ) async {
      await tallSurface(tester);
      var selected = 0;
      await tester.pumpWidget(
        page(
          pairs: [
            shipped(),
            AvailablePair(
              pack: LanguagePack.ruEn,
              dir: '/tmp/ru-en',
              missing: const [],
              shipped: true,
            ),
          ],
          currentId: 'eng-jp',
          onSelected: (_) => selected++,
        ),
      );
      await pick(tester, 'I speak', 'Russian');
      // Changing ONLY the native completes a pair immediately even when the
      // target stays ja (eng-jp -> ru-jp). This was the "switch back and forth"
      // bug: the old code activated only on target picks.
      expect(selected, 1);
      // The target selector then completes a different pair (ru-jp -> ru-en).
      await pick(tester, 'I am learning', 'English');
      expect(selected, 2);
    });

    testWidgets('re-picking the CURRENT built-in pair is a no-op', (
      tester,
    ) async {
      await tallSurface(tester);
      var selected = 0;
      await tester.pumpWidget(
        page(
          pairs: [shipped()],
          currentId: 'eng-jp',
          onSelected: (_) => selected++,
        ),
      );
      await pick(tester, 'I am learning', 'Japanese');
      expect(selected, 0);
      expect(find.text('Active in this chat'), findsOneWidget);
    });

    testWidgets('a custom pair already shipping is refused', (tester) async {
      await tallSurface(tester);
      await tester.pumpWidget(
        page(pairs: [shipped()], currentId: 'eng-jp', onSelected: (_) {}),
      );
      await pick(tester, 'My language', 'English');
      await pick(tester, 'Language to learn', 'Japanese');
      expect(find.text('Already built in — choose it above'), findsOneWidget);
    });

    testWidgets('an existing complete custom pair can be opened', (
      tester,
    ) async {
      await tallSurface(tester);
      var selected = 0;
      await tester.pumpWidget(
        page(
          pairs: [
            shipped(),
            // English→Dutch is not shipped, so it is a genuine custom pair.
            AvailablePair(
              pack: LanguagePack.discovered(target: 'nl', native: 'en'),
              dir: '/tmp/en-nl',
              missing: const [],
              shipped: false,
            ),
          ],
          currentId: 'eng-jp',
          onSelected: (_) => selected++,
        ),
      );
      await pick(tester, 'My language', 'English');
      await pick(tester, 'Language to learn', 'Dutch');
      await tester.tap(find.text('Open existing custom pair'));
      await tester.pumpAndSettle();
      expect(selected, 1);
    });

    testWidgets('an incomplete custom pair asks first and names its files', (
      tester,
    ) async {
      await tallSurface(tester);
      var selected = 0;
      await tester.pumpWidget(
        page(
          pairs: [
            shipped(),
            AvailablePair(
              pack: LanguagePack.discovered(target: 'ru', native: 'en'),
              dir: '/tmp/ru-en',
              missing: const ['master.md', 'correct.md'],
              shipped: false,
            ),
          ],
          currentId: 'eng-jp',
          onSelected: (_) => selected++,
        ),
      );
      await pick(tester, 'My language', 'English');
      await pick(tester, 'Language to learn', 'Russian');
      expect(find.text('English → Russian'), findsOneWidget);
      expect(find.textContaining('master.md'), findsWidgets);
      await tester.tap(find.text('Open existing custom pair'));
      await tester.pumpAndSettle();
      expect(selected, 0);
      expect(find.text('English → Russian is not finished'), findsOneWidget);
      await tester.tap(find.text('Use it anyway'));
      await tester.pumpAndSettle();
      expect(selected, 1);
    });

    testWidgets('Create custom pair passes target and native in that order', (
      tester,
    ) async {
      await tallSurface(tester);
      String? gotTarget;
      String? gotNative;
      await tester.pumpWidget(
        MaterialApp(
          home: PairPickerPage(
            pairs: [shipped()],
            currentId: 'eng-jp',
            onSelected: (_) =>
                fail('a just-created empty pair must not activate'),
            onCreateCustom: (target, native) async {
              gotTarget = target;
              gotNative = native;
              return const CustomPairResult(
                outcome: CustomPairOutcome.created,
                message: 'Created en-nl.',
              );
            },
          ),
        ),
      );
      await pick(tester, 'My language', 'English');
      await pick(tester, 'Language to learn', 'Dutch');
      await tester.tap(find.text('Create custom pair'));
      await tester.pumpAndSettle();
      expect(gotTarget, 'nl');
      expect(gotNative, 'en');
    });

    testWidgets('creating a pair refreshes the button in the same route', (
      tester,
    ) async {
      await tallSurface(tester);
      final created = LanguagePack.discovered(target: 'nl', native: 'en');
      var refreshes = 0;
      await tester.pumpWidget(
        page(
          pairs: [shipped()],
          currentId: 'eng-jp',
          onSelected: (_) => fail('a new empty pack must not activate'),
          onCreateCustom: (_, _) async => CustomPairResult(
            outcome: CustomPairOutcome.created,
            pack: created,
            message: 'Created en-nl.',
          ),
          onPacksChanged: () async {
            refreshes++;
            return [
              shipped(),
              AvailablePair(
                pack: created,
                dir: '/tmp/en-nl',
                missing: LanguagePack.requiredFiles,
                shipped: false,
              ),
            ];
          },
        ),
      );
      await pick(tester, 'My language', 'English');
      await pick(tester, 'Language to learn', 'Dutch');
      expect(find.text('Create custom pair'), findsOneWidget);
      await tester.tap(find.text('Create custom pair'));
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      expect(find.text('Open existing custom pair'), findsOneWidget,
          reason: 'the picker must not hold a pre-creation snapshot');
      expect(find.textContaining('Still TODO'), findsWidgets);
    });

    testWidgets('the custom guide expands in place', (tester) async {
      await tallSurface(tester);
      await tester.pumpWidget(
        page(
          pairs: [shipped()],
          currentId: 'eng-jp',
          onSelected: (_) {},
          referencesDir: '/data/kotoba/references',
        ),
      );
      expect(find.textContaining('ADD A PAIR WITH FILES ONLY'), findsNothing);
      await tester.tap(find.text('How to make a custom pair'));
      await tester.pumpAndSettle();
      // The guide now tells the whole file-only workflow, not just "copy a
      // file and translate it": folder path, all twelve files, dictionary
      // format and the don'ts.
      expect(find.textContaining('ADD A PAIR WITH FILES ONLY'), findsOneWidget);
      expect(find.textContaining('Yomitan v3'), findsOneWidget);
      expect(find.textContaining('CUSTOM_LANGUAGE_PAIRS.md'), findsOneWidget);
      expect(find.textContaining('ALWAYS in ENGLISH'), findsOneWidget,
          reason: 'the guide must not teach users to write prompts in the '
              'native language');
      expect(find.textContaining('/data/kotoba/references'), findsOneWidget,
          reason: 'the install must show its OWN references folder, which is '
              'the only path correct on every platform');
    });
  });
}

/// A resolver pointed at a discovered pack, built the way the app builds one.
PackResolver _resolver(String refsDir, String packId) {
  final codes = packId.split('-');
  return PackResolver(
    refsDir,
    pack: LanguagePack.discovered(target: codes[0], native: codes[1]),
  );
}
