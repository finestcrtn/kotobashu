import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../../core/brain/prompts/level_prompt.dart';
import '../../core/lang/language_pack.dart';
import '../../core/lang/pair_config.dart';
import '../../core/speech/edge_tts_client.dart';
import '../../core/speech/voice_bank.dart';
import '../../core/speech/voice_catalog.dart';
import '../../core/stt/language_pair.dart';
import '../../core/llm/local_model.dart';
import '../../core/models/download_mode.dart';
import '../../core/theme/app_theme.dart';
import '../../core/debug/debug_log.dart';
import '../../core/models/model_downloader.dart';
import '../../core/models/resource_manifest.dart';
import '../../core/storage/app_paths.dart';

const int stepTheme = 0;
const int stepModel = 1;
const int stepPreferences = 2;
const int stepPair = 3;
const int stepVoice = 4;
const int stepDownload = 5;
const int stepDone = 6;

/// First-launch setup, as **a small sequence of questions**.
///
/// The first version put a model list, three resource rows, a disk/RAM
/// preflight, an engine warning and two buttons on one scrolling page. It was
/// dense in a way that made every item harder to notice: nothing read as "the
/// thing you decide", so nothing did. One decision per screen:
///
///   1. which model  →  2. how replies and lookups work  →  3. get the files  →  4. done
///
/// The second screen asks about the four settings that change day-to-day
/// behaviour (reply translation, word lookup, theme preset, dark mode). They
/// are written to the same config keys the settings UI uses, so everything
/// remains changeable later — onboarding only sets the starting values.
///
/// Nothing auto-downloads. With a 4.9 GB default, starting unasked is not
/// defensible, and Jan stopped auto-downloading in v0.8.3 for the same reason.
class OnboardingPage extends StatefulWidget {
  /// The one big progress bar, as a fraction of everything being fetched.
  ///
  /// Extracted because the property that matters is a *sequence* property —
  /// "this must never go backwards" — and a getter over live widget state cannot
  /// be stepped through in a test. It is also the bug it now documents.
  ///
  /// `completed` is not optional. `isPresent` is **false for every completed
  /// family while a forced download is running**, because forcing makes `locate`
  /// return null on purpose. Counting only what the filesystem still reports
  /// meant the finished 5.23 GB chat model became zero bytes the instant it
  /// finished, and the bar climbed to 94% and then fell to ~2% when the 145 MB
  /// voice model began. A progress bar that moves backwards is worse than none,
  /// because it reads as "something has gone wrong" — and during testing it did.
  ///
  /// Returns null when nothing is running, so an idle screen shows no bar rather
  /// than a misleading 0% or a pointless 100%.
  static double? aggregateProgress({
    required List<ResourceItem> items,
    required Map<String, DownloadProgress> progress,
    required Set<String> completed,
    required bool Function(ResourceItem item) isPresent,
  }) {
    if (progress.isEmpty) return null;
    final totalNeeded = items.fold<int>(0, (s, i) => s + i.bytes);
    if (totalNeeded == 0) return null;
    var done = 0;
    for (final i in items) {
      final p = progress[i.id];
      if (p != null) {
        done += p.received;
      } else if (completed.contains(i.id) || isPresent(i)) {
        done += i.bytes;
      }
    }
    return (done / totalNeeded).clamp(0.0, 1.0);
  }

  /// The wording for one family row.
  ///
  /// Extracted from the widget because this is the part worth testing, and the
  /// states that matter most -- "downloading", and "downloaded" -- are the two a
  /// widget test cannot reach without actually fetching gigabytes over a
  /// network. Public so the tests can pin every branch.
  static String itemStateText({
    required OnboardingItemKind kind,
    required int bytes,
    required int remainingCount,
    required int artifactCount,
    required int remainingBytes,
    required bool justDownloaded,
    String? failure,
    DownloadProgress? progress,
    String? etaText,
  }) => switch (kind) {
    OnboardingItemKind.failed => 'Failed — $failure',
    OnboardingItemKind.downloading =>
      'Downloading ${(progress!.fraction * 100).toStringAsFixed(0)}%'
          '  ·  ${formatBytes(progress.received)}'
          '${progress.total > 0 ? ' of ${formatBytes(progress.total)}' : ''}'
          '${etaText != null ? '  ·  ~$etaText left' : ''}',
    OnboardingItemKind.ready =>
      justDownloaded
          ? 'Downloaded  ·  ${formatBytes(bytes)}'
          : 'Ready on this machine  ·  ${formatBytes(bytes)}',
    OnboardingItemKind.queued => 'Waiting',
    OnboardingItemKind.pending =>
      remainingCount == artifactCount
          ? '${formatBytes(bytes)} to download'
          : '$remainingCount of $artifactCount files'
                '  ·  ${formatBytes(remainingBytes)} to download',
  };

  const OnboardingPage({
    super.key,
    required this.paths,
    required this.selectedModelId,
    required this.onComplete,
    this.onUseLocalFiles,
  });

  final AppPaths paths;
  final String selectedModelId;

  /// Called with the chosen model id, whether anything was downloaded, and the
  /// four starting preferences. The host writes them to the same config keys
  /// the settings UI writes, so onboarding never owns these settings.
  final void Function(String modelId, bool fetched, OnboardingChoices choices)
      onComplete;

  /// Developer escape hatch: skip everything and use the files already on this
  /// machine. Removed before release.
  final VoidCallback? onUseLocalFiles;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

/// The starting values chosen on the preferences screen.
///
/// Defaults match the runtime defaults in [AppThemeController],
/// [OnlineTranslationsController] and [WordLookupSourceController], so a user
/// who taps straight through onboarding keeps the app's normal behaviour.
class OnboardingChoices {
  const OnboardingChoices({
    this.onlineTranslations = false,
    this.wordLookupSource = kWordLookupSourceGoogle,
    this.themeMode = 'light',
    this.themePreset = kDefaultThemePresetId,
    this.packId = 'eng-jp',
    this.targetLang = 'ja',
    this.nativeLang = 'en',
    this.level = kDefaultLevel,
    this.onlineTts = false,
    this.onlineVoice = kEdgePersona,
    this.onlineTtsSpeed = kDefaultSpeechSpeed,
    this.localVoiceId = kDefaultVoiceId,
  });

  final bool onlineTranslations;
  final String wordLookupSource;
  final String themeMode;
  final String themePreset;

  /// The built-in pair the chat starts in. Users can create custom pairs later
  /// in Settings; onboarding only offers the shipped ones.
  final String packId;
  final String targetLang;
  final String nativeLang;
  final int level;

  /// TTS provider and starting voice, chosen on their own page before the
  /// download step. Choosing online skips the 145 MB local voice download.
  final bool onlineTts;
  final String onlineVoice;
  final double onlineTtsSpeed;
  final int localVoiceId;
}

class _OnboardingPageState extends State<OnboardingPage> {
  int _step = stepTheme;
  late String _modelId = widget.selectedModelId;
  bool _online = false;

  bool _onlineTranslations = false;
  String _wordLookupSource = kWordLookupSourceGoogle;
  // Start from whatever Startup already applied from config.json, so a user
  // who does not care about theme can just tap Continue.
  String _themeMode = AppThemeController.isDark ? 'dark' : 'light';
  String _themePreset = AppThemeController.preset.value.id;

  /// Starting language pair and level. Both are written to the same config keys
  /// the settings pages use; onboarding only sets initial values.
  LanguagePack _pair = LanguagePack.fallback;
  int _level = kDefaultLevel;

  /// Starting TTS choice. Local is the default so an install that taps through
  /// behaves exactly as before, including downloading the local voice.
  bool _onlineTts = false;
  String _onlineVoice = kEdgePersona;
  int _localVoiceId = kDefaultVoiceId;

  /// The picker only needs labels and blurbs. The bundled file replaces this
  /// when it loads; keeping a list here means a missing asset never leaves the
  /// user with no level to choose from.
  static const List<LevelInfo> _fallbackLevels = [
    LevelInfo(1, 'For starters', '', 'Complete beginner'),
    LevelInfo(2, 'Beginner', '', 'A few everyday words'),
    LevelInfo(3, 'Intermediate', '', 'Simple everyday sentences'),
    LevelInfo(4, 'Advanced', '', 'Natural conversation'),
    LevelInfo(5, 'Fluent', '', 'No simplifying'),
  ];

  List<LevelInfo> _levels = _fallbackLevels;

  final Map<String, DownloadProgress> _progress = {};

  /// Families this run has already finished.
  ///
  /// Not derivable from the filesystem while a forced download is on: there,
  /// nothing is ever "present", so a completed item is indistinguishable from an
  /// untouched one until you leave the screen.
  final Set<String> _completed = {};
  final Map<String, String> _failures = {};
  final Map<String, CancellationToken> _cancels = {};
  bool _busy = false;
  bool _fetched = false;

  LocalModel get _model => LocalModelCatalog.resolveId(_modelId);

  ResourceManifest get _manifest => ResourceManifest(
    paths: widget.paths,
    chatModel: _model,
    includeChatModel: !_online,
    // An online voice needs no model files. The user can install the offline
    // voice later from Settings → Voice, where a download button now lives.
    includeTtsModel: !_onlineTts,
  );

  @override
  void initState() {
    super.initState();
    _loadLevels();
  }

  Future<void> _loadLevels() async {
    try {
      final raw = await rootBundle.loadString('assets/levels.json');
      final levels = parseLevels(raw);
      // A stub asset bundle (widget tests) can return an empty string. Never
      // replace the usable fallback with nothing.
      if (mounted && levels.isNotEmpty) setState(() => _levels = levels);
    } catch (e) {
      DebugLog.log('LEVEL', 'onboarding could not load levels: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return switch (_step) {
      stepTheme => _chooseTheme(context),
      stepModel => _choose(context),
      stepPreferences => _preferences(context),
      stepPair => _choosePairAndLevel(context),
      stepVoice => _chooseVoice(context),
      stepDownload => _download(context),
      _ => _done(context),
    };
  }

  // ---------- step 0: theme (full page, applies live) ----------

  Widget _chooseTheme(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
                children: [
                  Icon(Icons.palette_outlined, size: 44, color: cs.primary),
                  const SizedBox(height: 14),
                  Text('Choose a theme', style: tt.headlineSmall),
                  const SizedBox(height: 6),
                  Text(
                    'Changes apply as you tap. Pick what feels right — or just '
                    'continue to keep the current one.',
                    style: tt.bodyMedium
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  SegmentedButton<ThemeMode>(
                    key: const ValueKey('onboarding-theme-mode'),
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.light,
                        label: Text('Light'),
                        icon: Icon(Icons.light_mode_outlined),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        label: Text('Dark'),
                        icon: Icon(Icons.dark_mode_outlined),
                      ),
                    ],
                    selected: {
                      _themeMode == 'dark' ? ThemeMode.dark : ThemeMode.light,
                    },
                    onSelectionChanged: (values) {
                      final dark = values.first == ThemeMode.dark;
                      setState(() => _themeMode = dark ? 'dark' : 'light');
                      // Live feedback: main.dart rebuilds MaterialApp from
                      // this notifier, so the whole screen repaints now rather
                      // than only after onboarding finishes.
                      AppThemeController.themeMode.value =
                          dark ? ThemeMode.dark : ThemeMode.light;
                    },
                  ),
                  const SizedBox(height: 20),
                  for (final preset in kThemePresets) ...[
                    Card(
                      key: ValueKey('onboarding-theme-preset-${preset.id}'),
                      color: preset.id == _themePreset
                          ? cs.primaryContainer
                          : cs.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: preset.id == _themePreset
                              ? cs.primary
                              : cs.outlineVariant,
                          width: preset.id == _themePreset ? 2 : 1,
                        ),
                      ),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: preset
                              .paletteFor(Brightness.light)
                              .primary,
                          radius: 14,
                        ),
                        title: Text(
                          preset.label,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: preset.id == _themePreset
                                ? cs.onPrimaryContainer
                                : cs.onSurface,
                          ),
                        ),
                        subtitle: Text(
                          preset.description,
                          style: tt.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        trailing: preset.id == _themePreset
                            ? Icon(Icons.check_circle_rounded,
                                color: cs.primary)
                            : null,
                        onTap: () {
                          setState(() => _themePreset = preset.id);
                          AppThemeController.preset.value = preset;
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
            _footer(context, [
              FilledButton(
                onPressed: () => setState(() => _step = stepModel),
                child: const Text('Continue'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  // ---------- step 1: which model ----------

  Widget _choose(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
                children: [
                  Text(
                    'Which model?',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'It runs on this machine, offline. You can change it later.',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 22),
                  for (final m in LocalModelCatalog.all) ...[
                    _modelRow(context, m),
                    const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
            _footer(context, [
              FilledButton(
                // Always the middle screen, even when nothing is pending. It
                // then says "nothing to download", which is information; an
                // absent screen would leave the user unsure whether setup had
                // been skipped.
                onPressed: () => setState(() => _step = stepPreferences),
                child: const Text('Next'),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _online = true;
                  _step = stepPreferences;
                }),
                child: const Text('Use an online model instead'),
              ),
              if (widget.onUseLocalFiles != null)
                // Developer only, and labelled as such: this machine already
                // has a working engine, models and dictionaries, so there is
                // nothing to fetch. Shipping this in a release would let a user
                // walk into a broken app.
                TextButton(
                  onPressed: widget.onUseLocalFiles,
                  child: const Text(
                    'Developer: use files already on this machine',
                  ),
                ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _modelRow(BuildContext context, LocalModel m) {
    final cs = Theme.of(context).colorScheme;
    final selected = m.id == _modelId;
    final present = LocalModelCatalog.locate(m) != null;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: selected ? cs.primaryContainer : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: selected ? cs.primary : cs.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => setState(() => _modelId = m.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Icon(
                  selected ? Icons.check_circle : Icons.circle_outlined,
                  color: selected ? cs.primary : cs.outline,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.displayName,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          m.sizeLabel,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: cs.outline),
                        ),
                        if (present) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Already on this machine',
                            child: Icon(
                              Icons.offline_pin_outlined,
                              size: 14,
                              color: cs.outline,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      m.blurb,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- step 2: how replies and lookups work ----------

  Widget _preferences(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
                children: [
                  Text('How should it work?', style: tt.headlineSmall),
                  const SizedBox(height: 6),
                  Text(
                    'Starting values only — you can change all of these later '
                    'in settings.',
                    style: tt.bodyMedium
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 22),
                  Text('Translate replies', style: tt.titleSmall),
                  const SizedBox(height: 8),
                  _choiceCard(
                    context,
                    title: 'LLM translation',
                    detail: 'More accurate and works offline, but slower and '
                        'uses your device. Pick this if you have a strong GPU.',
                    icon: Icons.psychology_outlined,
                    selected: !_onlineTranslations,
                    onTap: () =>
                        setState(() => _onlineTranslations = false),
                  ),
                  const SizedBox(height: 8),
                  _choiceCard(
                    context,
                    title: 'Online translation',
                    detail: 'Needs internet, but fast on low-end devices. '
                        'Less accurate than the LLM tool.',
                    icon: Icons.cloud_outlined,
                    selected: _onlineTranslations,
                    onTap: () => setState(() => _onlineTranslations = true),
                  ),
                  const SizedBox(height: 20),
                  Text('Word lookup', style: tt.titleSmall),
                  const SizedBox(height: 8),
                  _choiceCard(
                    context,
                    title: 'Online API',
                    detail: 'Fast and cached, but needs internet and can be '
                        'less accurate.',
                    icon: Icons.flash_on_outlined,
                    selected: _wordLookupSource == kWordLookupSourceGoogle,
                    onTap: () => setState(() =>
                        _wordLookupSource = kWordLookupSourceGoogle),
                  ),
                  const SizedBox(height: 8),
                  _choiceCard(
                    context,
                    title: 'LLM lookup',
                    detail: 'Uses the sentence you tapped for a more accurate '
                        'meaning. Slower, but no internet needed.',
                    icon: Icons.translate_outlined,
                    selected: _wordLookupSource == kWordLookupSourceLlm,
                    onTap: () => setState(
                        () => _wordLookupSource = kWordLookupSourceLlm),
                  ),
                ],
              ),
            ),
            _footer(context, [
              FilledButton(
                onPressed: () => setState(() => _step = stepPair),
                child: const Text('Continue'),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => setState(() => _step = stepModel),
                child: const Text('Back'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _choiceCard(
    BuildContext context, {
    required String title,
    required String detail,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      color: selected ? cs.primaryContainer : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? cs.primary : cs.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: ListTile(
        key: ValueKey('onboarding-choice-$title'),
        leading: Icon(
          icon,
          color: selected ? cs.primary : cs.outline,
        ),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: selected ? cs.onPrimaryContainer : cs.onSurface,
          ),
        ),
        subtitle: Text(
          detail,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
        trailing: selected
            ? Icon(Icons.check_circle_rounded, color: cs.primary)
            : null,
        onTap: onTap,
        isThreeLine: true,
      ),
    );
  }

  // ---------- step 3: get the files ----------

  // ---------- step 3: language pair + level ----------

  /// Built-in pairs behave exactly like the settings picker: choose what the
  /// learner speaks, then what they are learning. Custom pairs are not offered
  /// here — the page says where to make one later.
  Widget _choosePairAndLevel(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final natives = <String>{
      for (final p in LanguagePack.all) p.native,
    }.toList();
    final targets = <String>{
      for (final p in LanguagePack.all)
        if (p.native == _pair.native) p.target,
    }.toList();

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
                children: [
                  Icon(Icons.translate_outlined, size: 44, color: cs.primary),
                  const SizedBox(height: 14),
                  Text('Your language pair', style: tt.headlineSmall),
                  const SizedBox(height: 6),
                  Text(
                    'Pick a ready-made pair to start with. You can create a '
                    'custom pair later in Settings → Language pair.',
                    style:
                        tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 20),
                  _pairAxisTile(
                    context,
                    label: 'I speak',
                    code: _pair.native,
                    icon: Icons.record_voice_over_outlined,
                    choices: natives,
                    onSelected: (code) {
                      final next = LanguagePack.shippedFor(_pair.target, code);
                      setState(() {
                        _pair = next ?? LanguagePack.fallback;
                        if (next == null) _pair = LanguagePack.shippedFor(
                              targetsFor(code).first,
                              code,
                            ) ??
                            LanguagePack.fallback;
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  _pairAxisTile(
                    context,
                    label: 'I am learning',
                    code: _pair.target,
                    icon: Icons.school_outlined,
                    choices: targets,
                    onSelected: (code) {
                      final next = LanguagePack.shippedFor(code, _pair.native);
                      if (next != null) setState(() => _pair = next);
                    },
                  ),
                  const SizedBox(height: 24),
                  Text('Your level', style: tt.titleSmall),
                  const SizedBox(height: 8),
                  if (_levels.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Levels will use the default until the level file is '
                        'available.',
                        style: tt.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    )
                  else
                    ..._levels.map(
                      (l) => RadioListTile<int>(
                        key: ValueKey('onboarding-level-${l.level}'),
                        value: l.level,
                        groupValue: _level,
                        title: Text('${l.level}. ${l.name}'),
                        subtitle: Text(l.blurb),
                        onChanged: (v) =>
                            setState(() => _level = clampLevel(v ?? _level)),
                      ),
                    ),
                ],
              ),
            ),
            _footer(context, [
              FilledButton(
                onPressed: () => setState(() => _step = stepVoice),
                child: const Text('Continue'),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => setState(() => _step = stepPreferences),
                child: const Text('Back'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  /// Targets available for one native language, from the shipped packs only.
  List<String> targetsFor(String native) => [
    for (final p in LanguagePack.all)
      if (p.native == native) p.target,
  ];

  Widget _pairAxisTile(
    BuildContext context, {
    required String label,
    required String code,
    required IconData icon,
    required List<String> choices,
    required ValueChanged<String> onSelected,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: ValueKey('onboarding-pair-$label'),
        leading: Icon(icon, color: cs.primary),
        title: Text(label,
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(color: cs.onSurfaceVariant)),
        subtitle: Text(LanguagePair.nameOf(code),
            style: Theme.of(context).textTheme.titleMedium),
        trailing: Icon(Icons.arrow_drop_down_rounded,
            color: cs.onSurfaceVariant),
        onTap: () async {
          final picked = await showModalBottomSheet<String>(
            context: context,
            builder: (_) => SafeArea(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  for (final c in choices)
                    ListTile(
                      key: ValueKey('onboarding-lang-$c'),
                      leading: Icon(
                        code == c
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 20,
                      ),
                      title: Text(LanguagePair.nameOf(c)),
                      subtitle: Text(c),
                      onTap: () => Navigator.of(context).pop(c),
                    ),
                ],
              ),
            ),
          );
          if (picked != null) onSelected(picked);
        },
      ),
    );
  }

  // ---------- step 4: voice provider + voice ----------

  /// One decision that changes what gets downloaded: the offline voice needs a
  /// 145 MB pinned model set; the online voice needs none. Either way the
  /// selected voice is written to the same config keys the Settings page uses.
  Widget _chooseVoice(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Voice')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          children: [
            Icon(Icons.record_voice_over_outlined, size: 44, color: cs.primary),
            const SizedBox(height: 14),
            Text('How should replies be spoken?', style: tt.headlineSmall),
            const SizedBox(height: 6),
            Text(
              'Your choice here decides what is downloaded. You can change it '
              'later in Settings → Voice.',
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: _ttsModeCard(
                    key: const ValueKey('onboarding-tts-local'),
                    online: false,
                    icon: Icons.memory_rounded,
                    title: 'Local',
                    subtitle: 'Offline · needs a voice download',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ttsModeCard(
                    key: const ValueKey('onboarding-tts-online'),
                    online: true,
                    icon: Icons.cloud_outlined,
                    title: 'Online',
                    subtitle: 'Natural voices · needs internet',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            if (_onlineTts) ...[
              Text('ONLINE VOICE', style: tt.titleSmall),
              const SizedBox(height: 8),
              for (final p in kEdgePersonaInfo)
                RadioListTile<String>(
                  key: ValueKey('onboarding-online-voice-${p.id}'),
                  value: p.id,
                  groupValue: _onlineVoice,
                  title: Text(p.name),
                  subtitle: Text('${p.gender} · ${p.tagline}'),
                  onChanged: (v) =>
                      setState(() => _onlineVoice = edgePersonaFromConfig(v)),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Text(
                  'No voice files are downloaded. One speaker reads every '
                  'language.',
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ] else ...[
              Text('OFFLINE VOICE', style: tt.titleSmall),
              const SizedBox(height: 8),
              for (final v in voicesForDisplay(null))
                RadioListTile<int>(
                  key: ValueKey('onboarding-local-voice-${v.id}'),
                  value: v.id,
                  groupValue: _localVoiceId,
                  title: Text(v.name),
                  subtitle: Text('${v.gender} · ${v.tagline}'),
                  onChanged: (value) =>
                      setState(() => _localVoiceId = value ?? _localVoiceId),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Text(
                  'The voice model will be downloaded on the next screen.',
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                    onPressed: () => setState(() => _step = stepDownload),
                    child: const Text('Continue'),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _step = stepPair),
                    child: const Text('Back'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ttsModeCard({
    required Key key,
    required bool online,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final cs = Theme.of(context).colorScheme;
    final selected = _onlineTts == online;
    return InkWell(
      key: key,
      onTap: () => setState(() => _onlineTts = online),
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: AnimatedContainer(
        duration: AppMotion.durationFor(context, AppMotion.tap),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? cs.primaryContainer : cs.surface,
          borderRadius: BorderRadius.circular(AppRadii.card),
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: selected ? cs.primary : cs.outline),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: selected ? cs.onPrimaryContainer : cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_circle_rounded, size: 18, color: cs.primary),
          ],
        ),
      ),
    );
  }

  Widget _download(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final manifest = _manifest;
    final pending = manifest.pending;
    final preflight = ResourcePreflight.measure(
      needBytes: manifest.totalBytes,
      ramRequiredBytes: _online ? 0 : _model.sizeBytes,
    );
    final running = _progress.isNotEmpty;

    return Scaffold(
      appBar: AppBar(title: const Text('Setting up')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        children: [
          // ONE thing to read. No per-family rows with per-family sizes: the
          // user did not choose three downloads, they chose one model and want
          // to know when it is ready.
          Text(
            running
                ? 'Downloading — ${formatBytes(manifest.pendingBytes)}'
                : pending.isEmpty
                // Nothing pending: say so, and do not ask for a download the
                // app would not perform. Every present file is reused.
                ? 'Nothing to download'
                : '${formatBytes(pending.fold<int>(0, (s, i) => s + i.bytes))}'
                      ' to download',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          if (_online)
            Text(
              _onlineTts
                  ? 'Online AI writes replies and the online voice speaks '
                      'them. Only dictation stays on this device.'
                  : 'Online AI writes replies. Voice and dictation stay on '
                      'this device; missing files will be downloaded.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          if (_online) const SizedBox(height: 6),
          if (running)
            Text(
              'This happens once. You can close the app and pick up where '
              'you left off.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            )
          else if (!preflight.hasDisk)
            Text(
              preflight.problems.join('\n'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.error),
            )
          else if (pending.isEmpty)
            Text(
              _onlineTts
                  ? 'Dictation is already on this machine. The online voice '
                      'needs no files.'
                  : _online
                  ? 'Voice and dictation are already on this machine.'
                  : 'Every model is already on this machine.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            )
          else
            Text(
              [
                if (preflight.freeBytes > 0)
                  '${formatBytes(preflight.freeBytes)} free on disk',
                if (preflight.ramTotalBytes > 0)
                  '${formatBytes(preflight.ramTotalBytes)} memory',
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          const SizedBox(height: 18),
          // One row per family, with its real state.
          //
          // This deliberately overrules the "one thing to read" rule above. That
          // rule was right about *choices* and wrong about *information*: the
          // user picks one chat model, but the app silently fetches three
          // families on their behalf. With only a headline and one bar, a
          // 145 MB voice model queued behind a 5.2 GB chat model is
          // indistinguishable from an app that forgot to download it at all —
          // which is exactly how it read during testing. No controls here: these
          // are not choices, they are facts about this machine.
          for (final item in manifest.items())
            _familyRow(context, cs, item, running),
          // Say so, loudly, when the developer switch is on. Without this the
          // screen looks like a bug: it is offering to download 5 GB that is
          // demonstrably already on the machine, and the obvious conclusion is
          // "the app does not know what it has".
          if (DownloadMode.force) ...[
            const SizedBox(height: 16),
            _banner(
              context,
              'Re-downloading everything, even files already on this machine. '
              'Delete the "force-download" file to switch this off.',
              cs,
              icon: Icons.science_outlined,
              isError: true,
            ),
          ],
          const SizedBox(height: 22),
          // One bar for one decision. Shown only when there is something to say:
          // an indeterminate bar means "working", so putting one up with nothing
          // pending is a lie — and it animates forever, which is also why the
          // tests cannot `pumpAndSettle` past it.
          if (_aggregate != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: _aggregate == 0 && running ? null : _aggregate,
                minHeight: 8,
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (running)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${(_aggregate! * 100).toStringAsFixed(0)}%  ·  '
                    '${_currentName()}'
                    '${_currentEta() != null ? '  ·  ${_currentEta()} left' : ''}',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    for (final t in _cancels.values) {
                      t.cancel();
                    }
                  },
                  child: const Text('Cancel'),
                ),
              ],
            ),
          for (final e in _failures.entries)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _label(e.key) + ': ' + e.value,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: cs.error),
              ),
            ),
          const SizedBox(height: 24),
          if (pending.isEmpty && !running)
            FilledButton(
              onPressed: () => setState(() => _step = stepDone),
              child: const Text('Continue'),
            )
          else
            FilledButton(
              onPressed: running || !preflight.ok
                  ? null
                  : () => _fetch(manifest),
              // Says what pressing it will actually do. On a retry it re-fetches
              // only what failed -- which is true, and worth showing, because the
              // alternative is a button that used to restart 5.57 GB of completed
              // work and gave the user no way to know that had changed.
              child: Text(_failures.isEmpty ? 'Download' : 'Retry'),
            ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: running
                ? null
                : () => setState(() => _step = stepVoice),
            child: const Text('Back'),
          ),
        ],
      ),
    );
  }

  double? get _aggregate => OnboardingPage.aggregateProgress(
    items: _manifest.items(),
    progress: _progress,
    completed: _completed,
    isPresent: (i) => i.isPresent(widget.paths),
  );

  String _currentName() {
    for (final i in _manifest.items()) {
      if (_progress.containsKey(i.id)) return i.label;
    }
    return '';
  }

  String? _currentEta() {
    for (final p in _progress.values) {
      if (p.eta != null) return _etaText(p.eta!);
    }
    return null;
  }

  String _label(String id) => switch (id) {
    'llm' => 'Chat model',
    'tts' => 'Voice',
    'stt' => 'Dictation',
    _ => id,
  };

  // ---------- step 3: done ----------

  Widget _done(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.check_circle, size: 56, color: cs.primary),
              const SizedBox(height: 20),
              Text(
                'Ready',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                _onlineTts
                    ? 'Online voice is selected. No voice files were needed.'
                    : _online
                    ? 'Online AI is selected. Voice and dictation are ready.'
                    : '${_model.displayName} is set up and running on this machine.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 30),
              FilledButton(
                onPressed: () => widget.onComplete(
                  _online ? 'cloud' : _modelId,
                  _fetched,
                  OnboardingChoices(
                    onlineTranslations: _onlineTranslations,
                    wordLookupSource: _wordLookupSource,
                    themeMode: _themeMode,
                    themePreset: _themePreset,
                    packId: _pair.id,
                    targetLang: _pair.target,
                    nativeLang: _pair.native,
                    level: _level,
                    onlineTts: _onlineTts,
                    onlineVoice: _onlineVoice,
                    localVoiceId: _localVoiceId,
                  ),
                ),
                child: const Text('OK'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- fetching ----------

  Future<void> _fetch(ResourceManifest manifest) async {
    setState(() => _busy = true);
    // Only used if an unexpected error escapes the loop below. Derive it from
    // the manifest so a skipped TTS (or LLM) family cannot mislabel a failure.
    var currentItemId =
        manifest.items().isEmpty ? '' : manifest.items().first.id;
    // Skip whatever this screen already finished, rather than re-deriving the
    // work list from `manifest.pending`.
    try {
      for (final item in manifest.items()) {
        currentItemId = item.id;
        if (_completed.contains(item.id)) continue;
        if (item.isPresent(widget.paths)) continue;
        final remaining = item.remaining(widget.paths);
        if (remaining.isEmpty) continue;
        final token = CancellationToken();
        _cancels[item.id] = token;
        try {
          // Drop any stale error from a previous attempt. The row used to keep
          // showing "Failed — …" while the retry was running, which read as
          // "the retry is broken too" even when it was succeeding.
          if (mounted) setState(() => _failures.remove(item.id));
          final dl = item.downloaderFor(widget.paths);
          // `remaining` both renames to the names the resolvers look for and drops
          // what is already present. Downloading the repository's spelling
          // produced a verified file the app could never find, and re-fetching a
          // file that is already there is the other half of the same mistake.
          for (final a in remaining) {
            await dl.download(
              a,
              cancel: token,
              onProgress: (p) {
                if (mounted) setState(() => _progress[item.id] = p);
              },
            );
          }
          if (mounted) {
            setState(() {
              _progress.remove(item.id);
              _failures.remove(item.id);
              // Remembered explicitly because under a forced re-download
              // `isPresent` can never become true -- by design -- so the row would
              // keep insisting the file is still missing, seconds after it
              // finished. Progress lives in the filesystem; "we did this" does not.
              _completed.add(item.id);
              _fetched = true;
            });
          }
        } on DownloadException catch (e) {
          if (mounted) {
            setState(() {
              _progress.remove(item.id);
              _failures[item.id] = e.message;
            });
          }
          break;
        } finally {
          _cancels.remove(item.id);
        }
      }
    } catch (e, st) {
      DebugLog.log('ONBOARD', 'unexpected in _fetch: $e\n$st');
      if (mounted) {
        setState(() => _failures[currentItemId] = '$e');
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (_failures.isEmpty) setState(() => _step = stepDone);
  }

  /// What one family is doing right now.
  ///
  /// Three states, and the distinction between them is the whole point: a file
  /// **already on disk**, a file **being fetched**, and a file **still to fetch**
  /// look identical behind one anonymous progress bar.
  Widget _familyRow(
    BuildContext context,
    ColorScheme cs,
    ResourceItem item,
    bool running,
  ) {
    final progress = _progress[item.id];
    final failure = _failures[item.id];
    final present =
        _completed.contains(item.id) || item.isPresent(widget.paths);
    final remaining = item.remaining(widget.paths);

    // During a forced run nothing ever reads as present, so the row has to fall
    // back to "this is queued behind something else" rather than claiming the
    // file is ready.
    final kind = switch ((
      _failures[item.id],
      _progress[item.id],
      present,
      running,
    )) {
      (final String f, _, _, _) => OnboardingItemKind.failed,
      (_, final DownloadProgress pr, _, _) => OnboardingItemKind.downloading,
      (_, _, true, _) => OnboardingItemKind.ready,
      (_, _, _, true) => OnboardingItemKind.queued,
      _ => OnboardingItemKind.pending,
    };
    final icon = switch (kind) {
      OnboardingItemKind.failed => Icons.error_outline_rounded,
      OnboardingItemKind.downloading => Icons.downloading_rounded,
      OnboardingItemKind.ready => Icons.check_circle_outline_rounded,
      OnboardingItemKind.queued => Icons.schedule_rounded,
      OnboardingItemKind.pending => Icons.cloud_download_outlined,
    };
    final color = switch (kind) {
      OnboardingItemKind.failed => cs.error,
      OnboardingItemKind.downloading => cs.primary,
      OnboardingItemKind.ready => cs.primary,
      OnboardingItemKind.queued => cs.outline,
      OnboardingItemKind.pending => cs.onSurfaceVariant,
    };
    final state = OnboardingPage.itemStateText(
      kind: kind,
      failure: _failures[item.id],
      progress: _progress[item.id],
      etaText: _progress[item.id]?.eta == null
          ? null
          : _etaText(_progress[item.id]!.eta!),
      bytes: item.bytes,
      remainingCount: remaining.length,
      artifactCount: item.artifacts.length,
      remainingBytes: remaining.fold<int>(0, (a, x) => a + x.sizeBytes),
      justDownloaded: _completed.contains(item.id),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          item.label,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                      ],
                    ),
                    const SizedBox(height: 2),
                    // What it is FOR. A user who did not choose these should be
                    // able to tell why five gigabytes are moving.
                    Text(
                      item.why,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      state,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: failure != null ? cs.error : color,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Per-family bar, so a stalled item is visibly stalled rather than
          // hidden inside a total that barely moves.
          if (progress != null && progress.fraction > 0) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress.fraction == 0 ? null : progress.fraction,
                minHeight: 4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _etaText(Duration d) =>
      d.inMinutes >= 1 ? '${d.inMinutes}m' : '${d.inSeconds}s';

  Widget _banner(
    BuildContext context,
    String text,
    ColorScheme cs, {
    IconData icon = Icons.info_outline_rounded,
    bool isError = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError
            ? cs.errorContainer.withValues(alpha: 0.35)
            : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 18,
            color: isError ? cs.onErrorContainer : cs.outline,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: isError ? cs.onErrorContainer : cs.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context, List<Widget> children) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

/// Which of the five things a family row can be saying.
enum OnboardingItemKind { pending, queued, downloading, ready, failed }
