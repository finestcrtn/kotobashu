// The download screen must say what it is doing with all three families.
//
// The headline used to be a total and a single anonymous bar. That is fine for
// a *choice* — the user picks one chat model — and useless for everything else,
// because the app fetches three families on the user's behalf: a 145 MB voice
// model queued behind a 5.2 GB chat model looks identical to an app that forgot
// to download it at all. That is not a hypothetical reading; it is how the
// forced-download test was misread, twice.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/download_mode.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:kotoba/src/features/onboarding/onboarding_page.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late AppPaths paths;
  late Map<String, int> virtualArtifacts;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_onb_rows');
    virtualArtifacts = {};
    paths = AppPaths(
      dataRoot: '${tmp.path}/data',
      modelsRoot: '${tmp.path}/models',
      cacheRoot: '${tmp.path}/cache',
      artifactPresenceCheck: (path, bytes) =>
          virtualArtifacts[p.normalize(path)] == bytes,
    );
    DownloadMode.override = false;
  });

  tearDown(() {
    DownloadMode.override = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    String model = 'gemma-4-e4b',
  }) => tester.pumpWidget(
    MaterialApp(
      home: OnboardingPage(
        paths: paths,
        selectedModelId: model,
        onComplete: (_, _, _) async {},
      ),
    ),
  );

  /// Theme → model list → preferences → language pair → voice → download.
  Future<void> openDownloadScreen(WidgetTester tester) async {
    await pumpScreen(tester);
    final themeContinue = find.widgetWithText(FilledButton, 'Continue');
    if (themeContinue.evaluate().isNotEmpty) {
      await tester.tap(themeContinue);
      await tester.pumpAndSettle();
    }
    final next = find.widgetWithText(FilledButton, 'Next');
    if (next.evaluate().isNotEmpty) {
      await tester.tap(next);
      await tester.pumpAndSettle();
    }
    final cont = find.widgetWithText(FilledButton, 'Continue');
    if (cont.evaluate().isNotEmpty) {
      await tester.tap(cont);
      await tester.pumpAndSettle();
    }
    // The language-pair screen sits between preferences and download.
    if (cont.evaluate().isNotEmpty) {
      await tester.tap(cont);
      await tester.pumpAndSettle();
    }
    // The voice provider screen is the new last decision before download.
    if (cont.evaluate().isNotEmpty) {
      await tester.tap(cont);
      await tester.pumpAndSettle();
    }
  }

  void provisionEverything() {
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
    _provision(
      virtualArtifacts,
      p.join(paths.llmDir, 'gguf', LocalModelCatalog.gemmaE4B.fileName),
      LocalModelCatalog.gemmaE4B.sizeBytes,
    );
  }

  testWidgets('names all three families, so nothing is invisible', (
    tester,
  ) async {
    await openDownloadScreen(tester);

    // No choice for these two — but they must still be accounted for.
    for (final label in ['Chat model', 'Voice', 'Dictation']) {
      expect(
        find.text(label),
        findsOneWidget,
        reason: '$label must be visible; a silent download is not consent',
      );
    }
    // And what each is for, since the user did not ask for two of the three.
    expect(find.textContaining('Speaks the replies'), findsOneWidget);
    expect(find.textContaining('Turns what you say'), findsOneWidget);
  });

  testWidgets('says a fully provisioned machine is ready', (tester) async {
    provisionEverything();
    await openDownloadScreen(tester);

    expect(find.text('Nothing to download'), findsOneWidget);
    expect(
      find.textContaining('Ready on this machine'),
      findsNWidgets(3),
      reason: 'all three families are on disk and must each say so',
    );
    // Not 'to download' -- the headline "Nothing to download" contains that
    // substring, so the assertion would pass for the wrong reason. 'MB to
    // download' only ever appears on a row that is genuinely waiting.
    expect(find.textContaining('MB to download'), findsNothing);
  });

  testWidgets('says what is still missing and how much it weighs', (
    tester,
  ) async {
    // Chat model present, the other two absent — the realistic first run.
    _provision(
      virtualArtifacts,
      p.join(paths.llmDir, 'gguf', LocalModelCatalog.gemmaE4B.fileName),
      LocalModelCatalog.gemmaE4B.sizeBytes,
    );
    await openDownloadScreen(tester);

    expect(find.textContaining('Ready on this machine'), findsOneWidget);
    expect(
      find.textContaining(formatBytes(TtsModelCatalog.totalBytes)),
      findsOneWidget,
    );
    expect(
      find.textContaining(formatBytes(SttModelCatalog.totalBytes)),
      findsOneWidget,
    );
  });

  testWidgets('partial presence is reported per file, not as "missing"', (
    tester,
  ) async {
    // Two of seven voice files on disk. "145 MB to download" would be a lie.
    final tts = TtsModelCatalog.all;
    for (final a in tts.take(2)) {
      _provision(
        virtualArtifacts,
        TtsModelCatalog.localPath(paths, a),
        a.sizeBytes,
      );
    }
    await openDownloadScreen(tester);

    // Counts what is LEFT, not what is there: "5 of 7 files" beside a size is
    // the useful fact, and it must not be reported as if all seven were absent.
    expect(find.textContaining('5 of 7 files'), findsOneWidget);
  });

  testWidgets(
    'a forced run offers all three, including the two already on disk',
    (tester) async {
      provisionEverything();
      DownloadMode.override = true;
      await openDownloadScreen(tester);

      expect(
        find.textContaining('Ready on this machine'),
        findsNothing,
        reason: 'nothing is trusted while forcing, and the screen must agree',
      );
      // Voice and dictation are small and sit behind a 5.2 GB chat model — exactly
      // the case that used to look like "the app forgot them".
      expect(
        find.textContaining(formatBytes(TtsModelCatalog.totalBytes)),
        findsOneWidget,
      );
      expect(
        find.textContaining(formatBytes(SttModelCatalog.totalBytes)),
        findsOneWidget,
      );
      expect(find.text('Download'), findsOneWidget);
    },
  );

  // The two states a widget test cannot reach without fetching gigabytes over a
  // network, and they are precisely the two the user asked about: what is being
  // downloaded right now, and what happened to it afterwards.
  group('row wording', () {
    String text(
      OnboardingItemKind kind, {
      int bytes = 5234075552,
      int remainingCount = 1,
      int artifactCount = 1,
      int remainingBytes = 5234075552,
      bool justDownloaded = false,
      String? failure,
      DownloadProgress? progress,
      String? etaText,
    }) => OnboardingPage.itemStateText(
      kind: kind,
      bytes: bytes,
      remainingCount: remainingCount,
      artifactCount: artifactCount,
      remainingBytes: remainingBytes,
      justDownloaded: justDownloaded,
      failure: failure,
      progress: progress,
      etaText: etaText,
    );

    test('downloading says how far along, how much, and how long', () {
      final out = text(
        OnboardingItemKind.downloading,
        progress: DownloadProgress(received: 1234567890, total: 5234075552),
        etaText: '4m',
      );
      expect(out, contains('Downloading 24%'));
      expect(out, contains('of 5.23 GB'));
      expect(out, contains('~4m left'));
    });

    test('a finished family says Downloaded, not Ready', () {
      // Under a forced run nothing is ever "present", so this is the only
      // signal the user gets that the download actually landed.
      expect(
        text(OnboardingItemKind.ready, justDownloaded: true),
        startsWith('Downloaded'),
      );
      expect(text(OnboardingItemKind.ready), contains('Ready on this machine'));
    });

    test('a queued family says Waiting, never claims a wrong size', () {
      expect(text(OnboardingItemKind.queued), 'Waiting');
    });

    test('a failure names itself', () {
      expect(
        text(OnboardingItemKind.failed, failure: 'HTTP 503'),
        contains('HTTP 503'),
      );
    });

    test('partial presence counts what is left, with the real size', () {
      final out = text(
        OnboardingItemKind.pending,
        bytes: 145000000,
        remainingCount: 5,
        artifactCount: 7,
        remainingBytes: 100000000,
      );
      expect(out, contains('5 of 7 files'));
      expect(out, contains('100 MB to download'));
      expect(
        out,
        isNot(contains('145 MB')),
        reason: 'reporting the full size when 100 MB remains is a lie',
      );
    });

    test('nothing present yet reports the whole size', () {
      expect(text(OnboardingItemKind.pending), contains('5.23 GB to download'));
    });
  });
}

void _provision(Map<String, int> virtualArtifacts, String path, int bytes) {
  virtualArtifacts[p.normalize(path)] = bytes;
}
