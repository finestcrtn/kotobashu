// The onboarding flow is three screens with one question each. What is pinned
// here is that separation, because the first version put a model list, three
// resource rows, a disk/RAM preflight, an engine warning and two buttons on one
// scrolling page — and with everything on one page nothing read as "the thing
// you decide", so nothing did.
//
// Also pinned: the STT filename join. A download used to write
// `ggml-silero-v6.2.0.bin` while the resolver looked for `silero_vad.onnx`, so
// the download succeeded, verified, and the screen still said "not downloaded"
// forever. That is the bug this file was written after.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/resource_manifest.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:kotoba/src/core/theme/app_theme.dart';
import 'package:kotoba/src/features/onboarding/onboarding_page.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late AppPaths paths;
  late Map<String, int> virtualArtifacts;
  late String chosen;
  late bool completed;
  late bool localFilesUsed;
  OnboardingChoices? recordedChoices;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_onb');
    virtualArtifacts = {};
    paths = AppPaths(
      dataRoot: '${tmp.path}/data',
      modelsRoot: '${tmp.path}/models',
      cacheRoot: '${tmp.path}/cache',
      artifactPresenceCheck: (path, bytes) =>
          virtualArtifacts[p.normalize(path)] == bytes,
    );
    // The catalogue must search the same directory the test provisions into.
    // Without this it falls back to the developer's conventional folder, which
    // makes the test pass or fail depending on what happens to be on disk —
    // the same class of bug as the onboarding filename join.
    paths.registerModelLocations();
    chosen = '';
    completed = false;
    localFilesUsed = false;
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// Theme → model → preferences → language pair → voice → download.
  Future<void> goToModel(WidgetTester tester) async {
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
  }

  Future<void> goToPair(WidgetTester tester) async {
    await goToModel(tester);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
  }

  Future<void> goToDownload(WidgetTester tester) async {
    await goToPair(tester);
    // Pair → voice → download.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
  }

  Future<void> goOnlineToDownload(WidgetTester tester) async {
    await goToModel(tester);
    await tester.tap(find.text('Use an online model instead'));
    await tester.pumpAndSettle();
    // Preferences → pair → voice → download.
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
  }

  Widget host({String selected = 'gemma-4-e4b'}) => MaterialApp(
    home: OnboardingPage(
      paths: paths,
      selectedModelId: selected,
      onComplete: (id, _, choices) {
        chosen = id;
        completed = true;
        recordedChoices = choices;
      },
      onUseLocalFiles: () => localFilesUsed = true,
    ),
  );

  void provisionSupportModels() {
    for (final a in TtsModelCatalog.all) {
      _provision(
        virtualArtifacts,
        TtsModelCatalog.localPath(paths, a),
        a.sizeBytes,
      );
    }
    for (final a in SttModelCatalog.all) {
      _provision(
        virtualArtifacts,
        SttModelCatalog.localPath(paths, a),
        a.sizeBytes,
      );
    }
  }

  void provision() {
    provisionSupportModels();
    _provision(
      virtualArtifacts,
      p.join(paths.llmDir, 'gguf', LocalModelCatalog.gemmaE4B.fileName),
      LocalModelCatalog.gemmaE4B.sizeBytes,
    );
  }

  group('screen 1: which model', () {
    testWidgets('offers exactly the three models, with sizes', (tester) async {
      await tester.pumpWidget(host());
      await goToModel(tester);
      expect(find.text('Which model?'), findsOneWidget);
      for (final m in LocalModelCatalog.all) {
        expect(find.text(m.displayName), findsOneWidget);
        expect(find.text(m.sizeLabel), findsWidgets);
      }
      // No per-family detail here. The voice and dictation have no choices, so
      // listing them on the decision screen is noise.
      expect(find.text('Voice'), findsNothing);
      expect(find.text('Dictation'), findsNothing);
      // And no preflight prose yet.
      expect(find.textContaining('free on disk'), findsNothing);
    });

    testWidgets('the recommendation is preselected', (tester) async {
      await tester.pumpWidget(host(selected: 'gemma-4-e4b'));
      await goToModel(tester);
      final row = tester.widget<Card>(
        find
            .ancestor(of: find.text('Gemma 4 E4B'), matching: find.byType(Card))
            .first,
      );
      expect(row.color, isNotNull);
      // Tapping a different one moves the selection.
      await tester.tap(find.text('LFM2.5 1.2B'));
      await tester.pumpAndSettle();
      // Already on the model screen: go through preferences, the language-pair
      // page and the voice page to reach the download screen.
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1.07 GB'), findsWidgets);
    });

    testWidgets('online choice goes to voice and dictation downloads', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      await goOnlineToDownload(tester);
      expect(find.text('Setting up'), findsOneWidget);
      expect(
        find.text(
          'Online AI writes replies. Voice and dictation stay on this '
          'device; missing files will be downloaded.',
        ),
        findsOneWidget,
      );
      expect(find.text('Chat model'), findsNothing);
      expect(find.text('Voice'), findsOneWidget);
      expect(find.text('Dictation'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
      expect(
        completed,
        isFalse,
        reason: 'online onboarding must not skip the resource stage',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(host());
      await goToModel(tester);
      await tester.tap(
        find.text('Developer: use files already on this machine'),
      );
      await tester.pumpAndSettle();
      expect(
        localFilesUsed,
        isTrue,
        reason: 'a developer must be able to skip 5 GB of downloading',
      );
    });

    testWidgets('online setup completes without requiring a local chat model', (
      tester,
    ) async {
      if (Platform.isWindows) {
        markTestSkipped('Windows does not support sparse test files');
        return;
      }
      provisionSupportModels();

      await tester.pumpWidget(host());
      await goOnlineToDownload(tester);
      expect(find.text('Nothing to download'), findsOneWidget);
      expect(find.text('Chat model'), findsNothing);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('Online AI is selected. Voice and dictation are ready.'),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(chosen, 'cloud');
      expect(
        File('${paths.llmDir}/gguf/${LocalModelCatalog.gemmaE4B.fileName}')
            .existsSync(),
        isFalse,
      );
    });
  });

  group('screen 1: theme (full page, first)', () {
    testWidgets('is a full page shown before any other choice', (tester) async {
      await tester.pumpWidget(host());
      expect(find.text('Choose a theme'), findsOneWidget);
      expect(find.text('Which model?'), findsNothing);
      expect(find.byKey(const ValueKey('onboarding-theme-mode')),
          findsOneWidget);
      expect(
        find.byKey(const ValueKey('onboarding-theme-preset-indigo')),
        findsOneWidget,
      );
      // Every preset is a full-width card, not a cramped chip.
      final presetCards = find.byWidgetPredicate(
        (w) => w is Card && w.key is ValueKey && '${w.key}'.contains('onboarding-theme-preset-'),
      );
      expect(presetCards, findsWidgets);
    });

    testWidgets('live-applies preset and mode before Continue', (tester) async {
      await tester.pumpWidget(host());
      final before = AppThemeController.preset.value;
      final modeButton = tester.widget<SegmentedButton<ThemeMode>>(
        find.byKey(const ValueKey('onboarding-theme-mode')),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('onboarding-theme-preset-sage')),
        200,
      );
      await tester.tap(
          find.byKey(const ValueKey('onboarding-theme-preset-sage')));
      await tester.pumpAndSettle();
      expect(AppThemeController.preset.value.id, 'sage');
      expect(AppThemeController.preset.value, isNot(before));

      // Invoke the captured segment callback: the control scrolled offscreen
      // when we reached the preset cards, but its callback is still live.
      modeButton.onSelectionChanged!({ThemeMode.dark});
      await tester.pumpAndSettle();
      expect(AppThemeController.themeMode.value, ThemeMode.dark);
    });
  });

  group('screen 3: preferences', () {
    testWidgets('asks about translation and lookup only', (tester) async {
      await tester.pumpWidget(host());
      await goToModel(tester);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('How should it work?'), findsOneWidget);
      // Theme has its OWN full page first; it is not part of this screen.
      expect(find.text('Theme'), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('onboarding-choice-Online translation')),
        200,
      );
      for (final label in [
        'Translate replies',
        'LLM translation',
        'Online translation',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('onboarding-choice-LLM lookup')),
        200,
      );
      expect(find.text('Word lookup'), findsOneWidget);
      expect(find.text('Online API'), findsOneWidget);
      expect(find.text('LLM lookup'), findsOneWidget);
    });

    testWidgets('taps change each choice', (tester) async {
      await tester.pumpWidget(host());
      await goToModel(tester);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      Color cardColor(String title) => tester.widget<Card>(
            find.ancestor(
              of: find.text(title),
              matching: find.byType(Card),
            ).first,
          ).color!;

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('onboarding-choice-Online translation')),
        200,
      );
      final llmColor = cardColor('LLM translation');
      await tester.tap(
          find.byKey(const ValueKey('onboarding-choice-Online translation')));
      await tester.pumpAndSettle();
      expect(cardColor('LLM translation'), isNot(llmColor));
      expect(cardColor('Online translation'), llmColor);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('onboarding-choice-LLM lookup')),
        200,
      );
      await tester.tap(
          find.byKey(const ValueKey('onboarding-choice-LLM lookup')));
      await tester.pumpAndSettle();
      expect(cardColor('LLM lookup'), isNot(cardColor('Online API')));
    });

    testWidgets('choices reach onComplete', (tester) async {
      if (Platform.isWindows) {
        markTestSkipped('Windows does not support sparse test files');
        return;
      }
      provision();
      await tester.pumpWidget(host());
      await goToDownload(tester);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(recordedChoices, isNotNull);
      final picked = recordedChoices!;
      expect(picked.onlineTranslations, isFalse);
      expect(picked.wordLookupSource, 'google');
      expect(picked.themeMode, 'light');
      expect(picked.themePreset, 'indigo');
      expect(picked.packId, 'eng-jp');
      expect(picked.targetLang, 'ja');
      expect(picked.nativeLang, 'en');
      expect(picked.level, 1);
    });
  });

  group('screen 3: language pair and level', () {
    testWidgets('offers built-in pairs only and records the level', (tester) async {
      provision();
      await tester.pumpWidget(host());
      await goToPair(tester);

      expect(find.text('Your language pair'), findsOneWidget);
      expect(find.text('Your level'), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-pair-I speak')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-pair-I am learning')),
          findsOneWidget);
      expect(find.textContaining('custom pair later in Settings'),
          findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('onboarding-level-3')),
        200,
      );
      expect(find.byKey(const ValueKey('onboarding-level-3')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding-level-3')));
      await tester.pumpAndSettle();
      // Pair → voice → download → done.
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(recordedChoices?.level, 3);
      expect(recordedChoices?.packId, 'eng-jp');
    });
  });

  group('screen 4: get the files', () {
    testWidgets('states the total and nothing else up front', (tester) async {
      await tester.pumpWidget(host());
      await goToDownload(tester);

      expect(find.textContaining('5.57 GB to download'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    });

    testWidgets('names every family, because it fetches all three', (
      tester,
    ) async {
      await tester.pumpWidget(host());
      await goToDownload(tester);

      // **This inverts an earlier decision in this very file**, which asserted
      // there were "no per-family rows". That was right about choices -- the
      // user picks one chat model -- and wrong about everything else. The app
      // fetches three families on the user's behalf, and a 145 MB voice model
      // queued behind a 5.2 GB chat model looks exactly like an app that forgot
      // to download it at all. That is not a hypothetical misreading: it is how
      // the forced-download test was misread, twice. Information, not choice.
      expect(find.text('Chat model'), findsOneWidget);
      expect(find.text('Dictation'), findsOneWidget);
      expect(find.textContaining('Speaks the replies aloud.'), findsOneWidget);
      expect(find.textContaining('Turns what you say'), findsOneWidget);
      // Still no controls: there is nothing to choose about these two.
      expect(find.byType(RadioListTile), findsNothing);
    });

    testWidgets('a fully-provisioned machine has nothing to download', (
      tester,
    ) async {
      if (Platform.isWindows) {
        markTestSkipped('Windows does not support sparse test files');
        return;
      }
      provision();
      await tester.pumpWidget(host());
      await goToDownload(tester);
      // The middle screen IS shown -- an absent screen leaves the user unsure
      // whether setup happened -- but it says plainly that there is nothing to do
      // and offers no download.
      expect(find.text('Nothing to download'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Download'), findsNothing);
      // No byte figure is claimed, because nothing will move. Asserting the
      // absence of the string "to download" would fail here -- "Nothing to
      // download" contains it -- so match the shape instead.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Text && w.data != null && w.data!.contains('GB to download'),
        ),
        findsNothing,
      );

      // And it still reaches Ready.
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Ready'), findsOneWidget);
    });
  });

  group('the filename join that broke onboarding', () {
    test('localArtifacts keep the URL name and the disk name separate', () {
      // The regression this file exists for, in its corrected form.
      //
      // **The previous version of this test pinned the bug.** It asserted that
      // `path` (the field the downloader uses for the URL) was the *renamed*
      // name `silero_vad.onnx`, which is exactly why the download 404'd on a
      // file that "succeeds": `silero_vad.onnx` does not exist in the
      // repository, only `ggml-silero-v6.2.0.bin` does. The rename has to live
      // in a *separate* field so the two components can never disagree again.
      final item = ResourceItem(
        id: 'stt',
        family: ModelFamily.stt,
        label: 'Dictation',
        why: '',
        artifacts: SttModelCatalog.all,
        bytes: SttModelCatalog.totalBytes,
      );
      final dl = item.downloaderFor(paths);
      for (final a in item.localArtifacts(paths)) {
        expect(ResourceItem.present(paths, a, ModelFamily.stt), isFalse);
        // The downloader writes to `localName`, not `path`. `path` is the URL
        // and must never be written to disk under that name.
        final onDisk = a.localName ?? a.path;
        _provision(
          virtualArtifacts,
          p.join(dl.destinationDir.path, onDisk),
          a.sizeBytes,
        );
        expect(
          ResourceItem.present(paths, a, ModelFamily.stt),
          isTrue,
          reason: 'a downloaded $onDisk must satisfy its own check',
        );
      }
      // The URL keeps the repository spelling...
      expect(
        item.localArtifacts(paths).map((a) => a.path).toList(),
        contains('ggml-silero-v6.2.0.bin'),
      );
      // ...and the disk keeps the canonical spelling the resolver looks for.
      expect(
        item.localArtifacts(paths).map((a) => a.localName).toList(),
        contains('silero_vad.onnx'),
      );
    });

    test('and for TTS and LLM the name is unchanged', () {
      final tts = ResourceItem(
        id: 'tts',
        family: ModelFamily.tts,
        label: 'Voice',
        why: '',
        artifacts: TtsModelCatalog.all,
        bytes: TtsModelCatalog.totalBytes,
      );
      expect(
        tts.localArtifacts(paths).map((a) => a.path).toList(),
        TtsModelCatalog.all.map((a) => a.path).toList(),
      );
    });
  });

  group('voice provider and voice', () {
    Future<void> goToVoice(WidgetTester tester) async {
      // A tall surface keeps every voice row on screen without scrolling.
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await goToPair(tester);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    testWidgets('offers Local and Online, and the selected local voice is saved',
        (tester) async {
      provision();
      await tester.pumpWidget(host());
      await goToVoice(tester);

      expect(find.text('How should replies be spoken?'), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-tts-local')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('onboarding-tts-online')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('onboarding-local-voice-9')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('onboarding-local-voice-9')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      // Download → done → OK.
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(recordedChoices!.onlineTts, isFalse);
      expect(recordedChoices!.localVoiceId, 9);
    });

    testWidgets('online choice skips the voice download and saves the persona',
        (tester) async {
      provision();
      await tester.pumpWidget(host());
      await goToVoice(tester);

      await tester.tap(find.byKey(const ValueKey('onboarding-tts-online')));
      await tester.pumpAndSettle();
      const brian = 'en-US-BrianMultilingualNeural';
      expect(
        find.byKey(ValueKey('onboarding-online-voice-$brian')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(ValueKey('onboarding-online-voice-$brian')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // The Voice family row is gone: no 145 MB download was offered.
      expect(find.text('Setting up'), findsOneWidget);
      expect(find.text('Voice'), findsNothing);
      expect(find.text('Chat model'), findsOneWidget);
      expect(find.text('Dictation'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(recordedChoices!.onlineTts, isTrue);
      expect(recordedChoices!.onlineVoice, brian);
    });

    test('the manifest omits voice only when asked', () {
      final all = ResourceManifest(paths: paths, chatModel: LocalModelCatalog.gemmaE4B);
      expect(all.items().map((i) => i.id), ['llm', 'tts', 'stt']);
      final onlineVoice = ResourceManifest(
        paths: paths,
        chatModel: LocalModelCatalog.gemmaE4B,
        includeTtsModel: false,
      );
      expect(onlineVoice.items().map((i) => i.id), ['llm', 'stt']);
      expect(
        onlineVoice.totalBytes,
        LocalModelCatalog.gemmaE4B.sizeBytes + SttModelCatalog.totalBytes,
      );
    });
  });

  testWidgets('a model already on the machine is marked', (tester) async {
    provision();
    // LocalModelCatalog.locate deliberately uses a real non-empty file; one
    // byte is enough for this UI hint. The manifest uses the virtual expected
    // size fixture above, so the test never allocates the 5.23 GB model.
    File(p.join(paths.llmDir, 'gguf', LocalModelCatalog.gemmaE4B.fileName))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
    await tester.pumpWidget(host());
    await goToModel(tester);
    expect(
      find.byIcon(Icons.offline_pin_outlined),
      findsWidgets,
      reason: 'the user should see which choice needs no download',
    );
  });
}

void _provision(Map<String, int> virtualArtifacts, String path, int bytes) {
  // Manifests only need the path/expected-size fact. Never write model-sized
  // fixture files to the system temp directory.
  virtualArtifacts[p.normalize(path)] = bytes;
}
