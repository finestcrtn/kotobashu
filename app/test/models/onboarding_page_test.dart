// The onboarding screen is the first thing a new user sees and the last thing
// anyone tests, so what is pinned here is the decisions it forces: the model
// sizes are stated, the preflight is visible BEFORE the button is pressed, and
// switching models changes what the button says it will download.
//
// It is a widget test because the failure mode is presentational: a screen that
// computes the right answer and does not show it is still wrong.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/core/models/stt_model_catalog.dart';
import 'package:kotoba/src/core/models/tts_model_catalog.dart';
import 'package:kotoba/src/core/storage/app_paths.dart';
import 'package:kotoba/src/features/onboarding/onboarding_page.dart';

void main() {
  late Directory tmp;
  late AppPaths paths;
  late String chosen;
  late bool completed;
  late bool cloudUsed;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('kotoba_onb');
    paths = AppPaths(
      dataRoot: '${tmp.path}/data',
      modelsRoot: '${tmp.path}/models',
      cacheRoot: '${tmp.path}/cache',
    );
    chosen = '';
    completed = false;
    cloudUsed = false;
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Widget host({String selected = 'gemma-4-e4b'}) => MaterialApp(
        home: OnboardingPage(
          paths: paths,
          selectedModelId: selected,
          onComplete: (id, fetched) {
            chosen = id;
            completed = true;
          },
          onUseCloud: () => cloudUsed = true,
        ),
      );

  testWidgets('lists every model with its size', (tester) async {
    await tester.pumpWidget(host());
    for (final m in LocalModelCatalog.all) {
      expect(find.text(m.displayName), findsOneWidget,
          reason: '${m.id} must be offered');
      expect(find.text(m.sizeLabel), findsWidgets,
          reason: '${m.id} must state its size');
    }
    expect(find.text('5.23 GB'), findsOneWidget);
    expect(find.text('731 MB'), findsOneWidget);
  });

  testWidgets('the preflight is visible before anything is downloaded',
      (tester) async {
    await tester.pumpWidget(host());
    // The button states the cost up front. It sums ALL THREE families, so it is
    // the chat model plus the voice plus dictation -- 5.23 + 0.15 + 0.19 GB.
    await tester.scrollUntilVisible(find.textContaining('Download '), 300);
    expect(find.textContaining('Download 5.57 GB'), findsOneWidget,
        reason: 'the button must say what will be downloaded and how much');
    // And the disk/RAM line is present, not computed later behind the click.
    expect(find.textContaining('free on disk'), findsOneWidget);
  });

  testWidgets('switching models changes the stated download size',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.scrollUntilVisible(find.textContaining('Download '), 300);
    expect(find.textContaining('Download 5.57 GB'), findsOneWidget);

    await tester.tap(find.text('LFM2.5 1.2B'));
    await tester.pumpAndSettle();

    expect(find.text('731 MB'), findsWidgets);
    expect(find.textContaining('Download 5.57 GB'), findsNothing,
        reason: 'the button must reflect the newly chosen model');
    await tester.scrollUntilVisible(find.textContaining('Download '), 300);
    expect(find.textContaining('Download 1.07 GB'), findsOneWidget);
  });

  testWidgets('the voice and dictation rows explain themselves',
      (tester) async {
    await tester.pumpWidget(host());
    expect(find.text('Voice'), findsOneWidget);
    expect(find.text('Speaks the replies aloud.'), findsOneWidget);
    expect(find.text('Dictation'), findsOneWidget);
    expect(find.text('Turns what you say into text.'), findsOneWidget);
  });

  testWidgets('the native-engine gap is stated rather than discovered later',
      (tester) async {
    await tester.pumpWidget(host());
    // On a machine with no llama-server, the user must learn that HERE. Finding
    // out at the first reply looks like a broken app. Scrolled to, because a
    // ListView only builds what is visible.
    await tester.scrollUntilVisible(
        find.textContaining('not yet available for this platform'), 300);
    expect(find.textContaining('not yet available for this platform'),
        findsOneWidget);
  });

  testWidgets('offers a cloud path that is not a dead end', (tester) async {
    await tester.pumpWidget(host());
    const cloud = 'Skip for now and use a cloud provider';
    // `scrollUntilVisible` stops the moment the widget EXISTS, which can leave
    // it below the fold of a 600px test viewport — and `tap` then derives an
    // offset outside the render tree. Keep scrolling until it is genuinely
    // hittable.
    for (var i = 0; i < 12; i++) {
      if (tester.any(find.text(cloud)) &&
          tester.getBottomLeft(find.text(cloud)).dy < 600) {
        break;
      }
      await tester.drag(find.byType(ListView), const Offset(0, -220));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text(cloud));
    await tester.pumpAndSettle();
    expect(cloudUsed, isTrue);
  });

  testWidgets('a fully-present install shows Start, not Download',
      (tester) async {
    // Everything already on disk: the button must stop asking for 5 GB.
    for (final a in TtsModelCatalog.all) {
      final f = File('${paths.ttsDir}/${a.path}')
        ..createSync(recursive: true);
      f.openSync(mode: FileMode.write).truncateSync(a.sizeBytes);
    }
    final gguf = File('${paths.llmDir}/gguf/${LocalModelCatalog.gemmaE4B.fileName}')
      ..createSync(recursive: true);
    gguf.openSync(mode: FileMode.write).truncateSync(
        LocalModelCatalog.gemmaE4B.sizeBytes);
    // Dictation too. Leaving it out made the button correctly read
    // "Download 190 MB and start", which is the point: every family counts.
    for (final a in SttModelCatalog.all) {
      final f = File(SttModelCatalog.localPath(paths, a))..createSync(recursive: true);
      f.openSync(mode: FileMode.write).truncateSync(a.sizeBytes);
    }

    await tester.pumpWidget(host());
    await tester.scrollUntilVisible(find.text('Start'), 300);
    await tester.pumpAndSettle();
    expect(find.text('Start'), findsOneWidget);
    expect(find.textContaining('Download '), findsNothing);
  });
}
