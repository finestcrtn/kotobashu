// Two provider choices had nothing behind them, and the app tried anyway:
//
//  * provider=online with no configured provider sat on "Connecting to AI…"
//    against a default URL with no key — a warmup that could only 429;
//  * provider=local "selected" Gemma 4 E4B — the catalogue default — on
//    machines that never downloaded it, dying on a bare Model-not-found even
//    when another GGUF was installed, and with nothing installed at all
//    failing the same unhelpful way.
//
// What this pins:
//  * both cases now land on a decision screen with real exits (configure /
//    download / switch), never a doomed spinner;
//  * an installed model is used in preference to an absent selection, and
//    the substitution is persisted;
//  * choosing Online in the provider picker with nothing configured asks
//    instead of switching.
//
// Boot is driven by alternating real waits (runAsync) with fake pumps: the
// boot chain mixes fake-async microtasks with real file IO, which only makes
// progress in that combination.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/local_llm_service.dart';
import 'package:kotoba/src/core/llm/local_model.dart';
import 'package:kotoba/src/features/chat/chat_page.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    // Plain setUp runs outside the fake-async zone, so real file IO is fine.
    tmp = await Directory.systemTemp.createTemp('kotoba_online_gate_');
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  void writeConfig(Map<String, dynamic> cfg) {
    File('${tmp.path}/config.json')
        .writeAsStringSync(jsonEncode(cfg), flush: true);
  }

  Map<String, dynamic> readConfig() =>
      jsonDecode(File('${tmp.path}/config.json').readAsStringSync())
          as Map<String, dynamic>;

  /// Real-time wait + fake pump cycles so the boot chain (which mixes
  /// fake-async microtasks with real file IO) can actually make progress.
  /// Generous: a cold suite runs boot while the disk is still warming, and a
  /// half-booted screen is exactly the state these tests must not assert on.
  Future<void> pumpBoot(WidgetTester tester, {required bool bootLlm}) async {
    await tester.pumpWidget(MaterialApp(
      home: ChatPage(storageRoot: tmp.path, bootLlm: bootLlm),
    ));
    for (var i = 0; i < 160; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// Pumps until [finder] matches, within a generous budget. The boot chain
  /// ends in a decision screen, not a timer; waiting for the screen itself is
  /// the honest synchronisation point. A cold full-suite run reads assets and
  /// GGUFs off a busy disk, so this can take far longer than a standalone one.
  Future<void> waitUntilFound(WidgetTester tester, Finder finder,
      {int budgetMs = 30000}) async {
    final steps = budgetMs ~/ 50;
    for (var i = 0; i < steps && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// Lets the fake timers the flow leaves behind (the 3-second switch toast)
  /// expire before teardown, which otherwise fails the "no pending timers"
  /// invariant while the assertion itself already passed.
  Future<void> flushToasts(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 4));
  }

  /// True when some GGUF on THIS machine is findable through the catalogue's
  /// own environment paths (conventional folder, KOTOBA_MODELS_DIR). The
  /// nothing-installed tests are only honest on a machine that has none.
  bool strayModelInstalled() {
    LocalModelCatalog.additionalDirs = const [];
    return LocalModelCatalog.preferredInstalled(null) != null;
  }

  group('launch with online chosen but no provider configured', () {
    testWidgets('shows the setup screen instead of warming up',
        (tester) async {
      writeConfig({'provider': 'online', 'providers': []});
      await pumpBoot(tester, bootLlm: false);

      expect(find.text('Online AI is not set up yet.'), findsOneWidget);
      expect(find.text('Configure online provider'), findsWidgets);
      expect(find.text('Use local AI'), findsWidgets);
      // No spinner means no request was attempted: the old path sat in
      // "Connecting to AI…" on a warmup that could never succeed.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Connecting to AI…'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the shipped boot path (bootLlm: true) skips the warmup too',
        (tester) async {
      // bootLlm true is what the real app runs with. With provider=online and
      // no configured provider there is nothing to start and nothing to call:
      // _initLlm must return without touching either provider branch.
      writeConfig({'provider': 'online', 'providers': []});
      await pumpBoot(tester, bootLlm: true);

      expect(find.text('Online AI is not set up yet.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('choosing Online from the provider picker', () {
    Future<void> openProviderPicker(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Provider: Local'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('asks to configure instead of switching into a dead load',
        (tester) async {
      writeConfig({'provider': 'local'});
      await pumpBoot(tester, bootLlm: false);
      await openProviderPicker(tester);

      await tester.tap(find.text('Online (OpenCode, cloud)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Online AI is not set up'), findsOneWidget);
      // And the choice was NOT persisted: the switch never happened, so the
      // next launch still boots local, not into a warmup that will fail.
      expect(readConfig()['provider'], 'local');
    });

    testWidgets('the dialog leads to the provider settings page',
        (tester) async {
      writeConfig({'provider': 'local'});
      await pumpBoot(tester, bootLlm: false);
      await openProviderPicker(tester);

      await tester.tap(find.text('Online (OpenCode, cloud)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Configure online provider')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('LLM Providers'), findsOneWidget);
      expect(find.textContaining('No providers configured'), findsOneWidget);
    });
  });

  group('local AI with nothing on disk', () {
    testWidgets('boot with provider=local lands on the download page',
        (tester) async {
      if (strayModelInstalled()) {
        markTestSkipped('this machine has a real GGUF somewhere');
        return;
      }
      writeConfig({'provider': 'local'});
      await pumpBoot(tester, bootLlm: true);

      await waitUntilFound(
          tester, find.text('No local model is installed.'));
      expect(find.text('No local model is installed.'), findsOneWidget);
      expect(find.text('Download or choose a local model'), findsOneWidget);
      expect(find.text('Configure online provider'), findsWidgets);
      // Never a doomed attempt on the default GGUF nobody downloaded.
      expect(find.textContaining('Model failed to load'), findsNothing);
      expect(find.textContaining('Model not found'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('"Use local AI" from the online screen leads here too',
        (tester) async {
      if (strayModelInstalled()) {
        markTestSkipped('this machine has a real GGUF somewhere');
        return;
      }
      writeConfig({'provider': 'online', 'providers': []});
      await pumpBoot(tester, bootLlm: false);
      await waitUntilFound(tester, find.text('Online AI is not set up yet.'));
      expect(find.text('Online AI is not set up yet.'), findsOneWidget);

      await tester.tap(find.text('Use local AI'));
      await waitUntilFound(
          tester, find.text('No local model is installed.'));

      expect(find.text('No local model is installed.'), findsOneWidget);
      expect(find.text('Download or choose a local model'), findsOneWidget);
      expect(readConfig()['provider'], 'local');
      // The switch announces itself with a 3s toast; let it expire before
      // teardown or the framework fails the pending-timers invariant.
      await flushToasts(tester);
    });
  });

  group('local AI with an installed model that is not the default', () {
    testWidgets('runs the installed file and persists the substitution',
        (tester) async {
      // Only the LFM exists; config still names Gemma. The old code "selected"
      // the absent default and died naming it.
      final ggufDir = Directory('${tmp.path}/models/llm/gguf')
        ..createSync(recursive: true);
      File('${ggufDir.path}/${LocalModelCatalog.lfmSmall.fileName}')
          .writeAsBytesSync([1, 2, 3]);

      // The app must reach the llama START with LFM. The test runner has no
      // engine next to it, so the start fails fast instead of ever spawning
      // a server — but a machine that DOES have a reachable build must not
      // run this test at all.
      if (LlamaRuntimeLocator().resolve() != null) {
        markTestSkipped('a llama-server binary is reachable from tests');
        return;
      }
      // And no OTHER catalogue model may already be installed, or the app is
      // entitled to run that one instead.
      LocalModelCatalog.additionalDirs = const [];
      for (final m in LocalModelCatalog.all) {
        if (m.id == LocalModelCatalog.lfmSmall.id) continue;
        if (LocalModelCatalog.locate(m) != null) {
          markTestSkipped('${m.id} is installed on this machine');
          return;
        }
      }

      // Reach the switch through the online screen's shallow path
      // (bootLlm:false, tap "Use local AI"): the substitution then runs on
      // the tap, not on the deep asset-loading tail of boot.
      writeConfig({
        'provider': 'online',
        'providers': [],
        'localModel': 'gemma-4-e4b',
      });
      await pumpBoot(tester, bootLlm: false);
      await waitUntilFound(tester, find.text('Online AI is not set up yet.'));

      await tester.tap(find.text('Use local AI'));
      await waitUntilFound(
          tester, find.textContaining('Model failed to load'));

      // Not the nothing-installed screen…
      expect(find.text('No local model is installed.'), findsNothing);
      // …and the failure names the model it ACTUALLY tried.
      expect(find.textContaining('Model failed to load: LFM2.5 1.2B'),
          findsOneWidget);
      // The switch is durable: the next launch agrees with this one.
      expect(readConfig()['localModel'], 'lfm2.5-1.2b');
      expect(readConfig()['provider'], 'local');
      // The switch toast's 3s timer must not outlive the test.
      await flushToasts(tester);
    });
  });
}
