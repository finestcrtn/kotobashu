import 'package:flutter/material.dart';

import 'core/debug/debug_log.dart';
import 'core/lang/pair_config.dart';
import 'core/llm/local_model.dart';
import 'core/platform/app_platform.dart';
import 'core/speech/edge_tts_client.dart';
import 'core/speech/voice_bank.dart';
import 'core/speech/voice_catalog.dart';
import 'core/storage/app_paths.dart';
import 'core/storage/app_paths_flutter.dart';
import 'core/storage/app_storage.dart';
import 'core/theme/app_theme.dart';
import 'features/onboarding/onboarding_page.dart';
import 'features/shell/app_shell.dart';

/// Decides between onboarding and the app, and owns the switch between them.
///
/// **The gate is `onboarded` in `config.json`, not the presence of model files.**
/// Those are different questions. A file-based gate reappears whenever anything
/// is missing — a user who deletes a model, or a machine that loses one, would
/// be dropped back into a welcome screen mid-use with no way past it. A marker
/// set once, and cleared only by an explicit reset, means setup is something the
/// user *did*, not something the app re-litigates on every launch.
class Startup extends StatefulWidget {
  const Startup({super.key, this.storageRoot});

  /// Tests inject a temp data root so onboarding decisions do not read — or
  /// write — the developer's own config.
  final String? storageRoot;

  @override
  State<Startup> createState() => _StartupState();
}

class _StartupState extends State<Startup> {
  AppStorage? _storage;
  AppPaths? _paths;
  Object? _error;

  /// Bumped by Reset so the gate below re-evaluates immediately rather than at
  /// the next launch. Without it, "Reset everything" cleared the chats and left
  /// the user in the app with no way back to setup — which is the one thing they
  /// would want after resetting.
  final ValueNotifier<int> _epoch = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    try {
      final storage = AppStorage(
        widget.storageRoot ?? await AppStorage.systemDefaultRoot(),
      );
      await storage.init();
      final config = await storage.readJson(storage.configFile());
      AppThemeController.setFromConfig(
        config?['themeMode'],
        config?['themePreset'],
      );
      final paths = await appPathsSystemDefault();
      // BEFORE anything can look for a model, and notably before onboarding —
      // onboarding is where models are downloaded, and a GGUF it fetched has to
      // be findable the moment it lands.
      paths.registerModelLocations();
      if (!mounted) return;
      setState(() {
        _storage = storage;
        _paths = paths;
      });
    } catch (e, st) {
      DebugLog.log('STARTUP-ERR', 'boot failed: $e\n$st');
      if (mounted) setState(() => _error = e);
    }
  }

  Future<bool> _onboarded() async {
    final cfg = await _storage!.readJson(_storage!.configFile());
    return cfg?['onboarded'] == true;
  }

  Future<void> _markOnboarded(
    String modelId, {
    required bool fetched,
    OnboardingChoices? choices,
  }) async {
    final picked =
        choices ??
        OnboardingChoices(
          onlineTranslations: OnlineTranslationsController.enabled.value,
          wordLookupSource: WordLookupSourceController.source.value,
          themeMode: AppThemeController.isDark ? 'dark' : 'light',
          themePreset: AppThemeController.preset.value.id,
        );
    // Keep the live notifiers in step with the config we are about to write.
    // ChatPage re-reads all four at boot, but the theme is observed by main.dart
    // immediately, so leaving it stale would show one theme then switch.
    OnlineTranslationsController.enabled.value = picked.onlineTranslations;
    WordLookupSourceController.source.value = wordLookupSourceFromConfig(
      picked.wordLookupSource,
    );
    AppThemeController.setFromConfig(picked.themeMode, picked.themePreset);
    OnlineTtsController.enabled.value = picked.onlineTts;
    // Onboarding now chooses only the provider. Voice and rate keep their
    // shipped defaults; the settings page owns them from here on.
    OnlineTtsVoiceController.persona.value = kEdgePersona;
    OnlineTtsSpeedController.speed.value = kDefaultSpeechSpeed;
    await _storage!.writeJson(_storage!.configFile(), {
      'onboarded': true,
      'localModel': modelId,
      // The provider follows the onboarding choice: cloud onboarding picks the
      // online provider, everything else defaults to local/offline. A missing
      // key elsewhere falls back to local, so this is what makes "online only
      // if the user asked for it" true.
      'provider': modelId == 'cloud' ? 'online' : 'local',
      // These are the SAME keys the settings UI writes. Onboarding chooses
      // starting values; nothing about these settings is onboarding-owned.
      kConfigOnlineTranslations: picked.onlineTranslations,
      kConfigWordLookupSource: wordLookupSourceFromConfig(
        picked.wordLookupSource,
      ),
      'themeMode': picked.themeMode == 'dark' ? 'dark' : 'light',
      'themePreset': picked.themePreset,
      // The pair and level the first chat opens with. These are the SAME keys
      // the settings pages write, so onboarding only sets starting values.
      kConfigPackId: picked.packId,
      kConfigTargetLang: picked.targetLang,
      kConfigNativeLang: picked.nativeLang,
      'level': picked.level,
      // The voice provider and voice chosen in onboarding. These are the SAME
      // keys the TTS settings page writes; onboarding only sets starting values.
      // Picking online here is why the local voice family can be skipped below.
      kConfigOnlineTts: picked.onlineTts,
      kConfigOnlineTtsVoice: kEdgePersona,
      kConfigOnlineTtsSpeed: kDefaultSpeechSpeed,
      // Grammar proofreading is opt-in. Off means a manual button on the last
      // user bubble, no extra LLM call after each reply.
      kConfigAutoGrammarCheck: false,
      // "How to say that" explains its translation automatically; turning the
      // setting off reveals a manual "Explain translation" button instead.
      kConfigHowToSayAutoExplain: true,
      'voiceId': kDefaultVoiceId,
      'ttsSpeed': kDefaultSpeechSpeed,
      // Recorded rather than inferred: a later "why is it downloading 5 GB" can
      // be answered from the config, and a reinstall that skips the fetch is
      // visible instead of silent.
      'onboardedFetchedModels': fetched,
    });
  }

  @override
  Widget build(BuildContext context) {
    final err = _error;
    if (err != null) return _StartupError(error: err, retry: _boot);
    final storage = _storage;
    final paths = _paths;
    if (storage == null || paths == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return ValueListenableBuilder<int>(
      valueListenable: _epoch,
      builder: (context, _, __) => FutureBuilder<bool>(
        future: _onboarded(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          if (snap.data == true) {
            // The top-level selector lives here, above the app: Chat stays the
            // first and unchanged mode, Decode is a sibling mini app.
            return AppShell(
              storageRoot: storage.path,
              paths: paths,
              // Without this the notifier exists but nothing listens to it, and
              // Reset clears the marker without the gate noticing until the next
              // launch -- which is exactly what was reported.
              settingsEpoch: _epoch,
            );
          }
          return OnboardingPage(
            paths: paths,
            // Android has exactly one local model; desktop keeps its existing
            // default. The onboarding screen resolves this per platform too.
            selectedModelId: LocalModelCatalog.resolveIdFor(
              'gemma-4-e4b',
              android: AppPlatform.isAndroid,
            ).id,
            onComplete: (modelId, fetched, choices) async {
              await _markOnboarded(modelId, fetched: fetched, choices: choices);
              if (!mounted) return;
              setState(() {});
            },
            onUseLocalFiles: () async {
              // Developer escape hatch. This machine has a working engine,
              // models and dictionaries, so there is nothing to fetch — and forcing
              // a developer to download 5 GB to test a change is how a staging
              // step gets skipped and a broken build gets tested instead.
              //
              // Removed before release: shipping it would let a real user walk
              // past setup into an app that cannot start.
              await _markOnboarded('local-files', fetched: false);
              if (!mounted) return;
              setState(() {});
            },
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _epoch.dispose();
    super.dispose();
  }
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.error, required this.retry});
  final Object error;
  final Future<void> Function() retry;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 42),
            const SizedBox(height: 14),
            Text(
              'Kotobashu could not start',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              '$error',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () => retry(),
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    ),
  );
}
