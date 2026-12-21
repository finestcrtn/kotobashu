// CustomDrill mini app — pick a premade lesson or type any topic, generate a
// resource locally with small chained tools, and play Duolingo-style drills.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/brain/llm_client.dart';
import '../../core/lang/pair_config.dart';
import '../../core/storage/app_storage.dart';
import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';
import '../chat/app_toast.dart';
import 'custom_drill_engine.dart';
import 'custom_drill_generator.dart';
import 'custom_drill_player.dart';
import 'custom_drill_premade.dart';
import 'custom_drill_resource.dart';
import 'custom_drill_store.dart';

class CustomDrillPage extends StatefulWidget {
  const CustomDrillPage({
    super.key,
    this.storageRoot,
    this.settingsEpoch,
    required this.client,
    this.pair,
    this.onOverlayOpenChanged,
    this.onOpenGlobalSettings,
    this.generator,
    this.premadeLoader,
    this.store,
  });

  final String? storageRoot;
  final ValueNotifier<int>? settingsEpoch;

  /// Shared app LLM client (local or the user's chosen online provider).
  final LlmClient client;

  /// Test seam. In the app the pair is read from config.
  final LanguagePair? pair;

  /// Hides the floating shell switcher while a lesson is being played.
  final ValueChanged<bool>? onOverlayOpenChanged;

  final Future<void> Function()? onOpenGlobalSettings;

  /// Test seam for content generation.
  final DrillGenerator? generator;

  /// Test seam for bundled premade resources.
  final Future<List<DrillResource>> Function()? premadeLoader;

  /// Test seam for the generated-resource cache.
  final CustomDrillStore? store;

  @override
  State<CustomDrillPage> createState() => _CustomDrillPageState();
}

class _CustomDrillPageState extends State<CustomDrillPage> {
  AppStorage? _storage;
  CustomDrillStore? _store;
  LanguagePair _pair = const LanguagePair(target: 'ja', native_: 'en');
  bool _ready = false;
  String? _bootError;

  List<DrillResource> _premade = const [];
  List<DrillResource> _generatedAll = const [];
  DrillSession? _activeSession;

  final TextEditingController _topicController = TextEditingController();
  DrillLevel _level = DrillLevel.easy;
  bool _generating = false;
  CancelToken? _genCancel;
  final Map<String, DrillStepUpdate> _stepUpdates = {};
  String? _generationError;
  DrillGenerationOutcome? _lastOutcome;

  @override
  void initState() {
    super.initState();
    widget.settingsEpoch?.addListener(_onSettingsChanged);
    _boot();
  }

  @override
  void didUpdateWidget(covariant CustomDrillPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settingsEpoch != widget.settingsEpoch) {
      oldWidget.settingsEpoch?.removeListener(_onSettingsChanged);
      widget.settingsEpoch?.addListener(_onSettingsChanged);
      _onSettingsChanged();
    }
  }

  @override
  void dispose() {
    widget.settingsEpoch?.removeListener(_onSettingsChanged);
    _genCancel?.cancel();
    _topicController.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) _boot();
  }

  Future<void> _boot() async {
    try {
      final root = widget.storageRoot ?? await AppStorage.systemDefaultRoot();
      _storage = AppStorage(root);
      try {
        Directory(root).createSync(recursive: true);
      } catch (_) {}
      Map<String, dynamic>? cfg;
      try {
        final decoded = jsonDecode(_storage!.configFile().readAsStringSync());
        if (decoded is Map<String, dynamic>) cfg = decoded;
      } catch (_) {}
      final pair = widget.pair ?? configuredPair(cfg);
      final store = widget.store ?? CustomDrillStore(_storage!.path);
      final premade =
          await (widget.premadeLoader ?? loadPremadeDrillResources)();
      final generated = await store.loadGenerated();
      if (!mounted) return;
      setState(() {
        _pair = pair;
        _store = store;
        _premade = premade;
        _generatedAll = generated;
        _ready = true;
        _bootError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ready = true;
        _bootError = 'CustomDrill could not start: $e';
      });
    }
  }

  List<DrillResource> get _premadeForPair =>
      _premade.where((r) => r.matchesPair(_pair)).toList();
  List<DrillResource> get _generatedForPair =>
      _generatedAll.where((r) => r.matchesPair(_pair)).toList();

  void _startResource(DrillResource resource) {
    final session = buildDrillSession(resource);
    if (session.exercises.isEmpty) {
      showAppToast(
        context,
        'No drills could be built from this lesson yet',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _activeSession = session;
    });
    widget.onOverlayOpenChanged?.call(true);
  }

  void _exitSession() {
    setState(() {
      _activeSession = null;
      _stepUpdates.clear();
      _lastOutcome = null;
      _generationError = null;
    });
    widget.onOverlayOpenChanged?.call(false);
  }

  Future<void> _deleteGenerated(DrillResource resource) async {
    final store = _store;
    if (store == null) return;
    await store.deleteGenerated(resource);
    final list = await store.loadGenerated();
    if (!mounted) return;
    setState(() => _generatedAll = list);
  }

  void _onStep(DrillStepUpdate update) {
    if (!mounted) return;
    setState(() => _stepUpdates[update.id] = update);
  }

  Future<void> _generate() async {
    if (_generating) return;
    final topic = _topicController.text.trim();
    if (topic.isEmpty) {
      showAppToast(context, 'Type a topic first', icon: Icons.edit_outlined);
      return;
    }
    FocusScope.of(context).unfocus();
    final token = CancelToken();
    setState(() {
      _generating = true;
      _generationError = null;
      _lastOutcome = null;
      _stepUpdates.clear();
      _genCancel = token;
    });
    final generator =
        widget.generator ?? LlmDrillGenerator(client: widget.client);
    try {
      final outcome = await generator.generate(
        topic: topic,
        level: _level,
        pair: _pair,
        onUpdate: _onStep,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final store = _store;
      if (store != null) await store.saveGenerated(outcome.resource);
      final list = store == null ? _generatedAll : await store.loadGenerated();
      if (!mounted) return;
      setState(() {
        _generating = false;
        _genCancel = null;
        _generatedAll = list;
        _lastOutcome = outcome;
      });
      if (outcome.allOk) {
        _startResource(outcome.resource);
      } else {
        final failed = outcome.failedStep;
        showAppToast(
          context,
          failed == null
              ? 'Lesson created with a missing part'
              : '${failed.label} failed — word drills are still ready',
          icon: Icons.info_outline_rounded,
        );
      }
    } on LlmCancelledException {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _genCancel = null;
        _stepUpdates.clear();
        _generationError = null;
        _lastOutcome = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _genCancel = null;
        _generationError = e is DrillGenerationException
            ? '${_capitalize(e.part)} failed: ${e.message}'
            : 'Could not generate this lesson: $e';
      });
      showAppToast(
        context,
        'Generation failed',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  void _cancelGeneration() {
    _genCancel?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (!_ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final session = _activeSession;
    return Scaffold(
      backgroundColor: cs.surface,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [cs.surfaceContainerLow, cs.surface],
          ),
        ),
        child: session != null
            ? CustomDrillPlayer(session: session, onExit: _exitSession)
            : _buildStartScreen(context, cs),
      ),
    );
  }

  Widget _buildStartScreen(BuildContext context, ColorScheme cs) {
    final premade = _premadeForPair;
    final generated = _generatedForPair;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: Row(
              children: [
                const Spacer(),
                IconButton(
                  key: const ValueKey('custom-drill-settings'),
                  tooltip: 'Global settings',
                  icon: const Icon(Icons.settings_outlined, size: 20),
                  onPressed: widget.onOpenGlobalSettings,
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeader(cs),
                      const SizedBox(height: 20),
                      if (_bootError != null) ...[
                        _ErrorCard(message: _bootError!),
                        const SizedBox(height: 14),
                      ],
                      if (premade.isNotEmpty) ...[
                        _sectionTitle(cs, 'Premade lessons'),
                        for (final resource in premade) ...[
                          _ResourceCard(
                            key: ValueKey(
                              'custom-drill-premade-${resource.topic}',
                            ),
                            resource: resource,
                            onTap: () => _startResource(resource),
                          ),
                          const SizedBox(height: 10),
                        ],
                        const SizedBox(height: 8),
                      ],
                      _buildGeneratorCard(context, cs),
                      if (generated.isNotEmpty) ...[
                        const SizedBox(height: 22),
                        _sectionTitle(cs, 'Your generated lessons'),
                        for (final resource in generated) ...[
                          _ResourceCard(
                            key: ValueKey(
                              'custom-drill-generated-${resource.topic}-${resource.level.id}',
                            ),
                            resource: resource,
                            onTap: () => _startResource(resource),
                            onDelete: () => _deleteGenerated(resource),
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                      const SizedBox(height: 8),
                      Text(
                        'Paired with ${LanguagePair.nameOf(_pair.native_)} → '
                        '${LanguagePair.nameOf(_pair.target)}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(ColorScheme cs) {
    return Column(
      children: [
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.extension_rounded,
            size: 40,
            color: cs.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'CustomDrill',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Quick practice made from any topic',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _sectionTitle(ColorScheme cs, String text) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.4,
        color: cs.onSurfaceVariant,
      ),
    ),
  );

  Widget _buildGeneratorCard(BuildContext context, ColorScheme cs) {
    final steps = <Widget>[];
    for (final id in const ['words', 'sentences']) {
      final update = _stepUpdates[id];
      if (update != null) steps.add(_StepRow(update: update, cs: cs));
    }
    final partial = _lastOutcome;
    final showPartialPlay = partial != null && !partial.allOk && !_generating;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Make a lesson from any topic',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'The local AI builds a word list, then sentences. Each step is '
            'generated and checked separately.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('custom-drill-topic-input'),
            controller: _topicController,
            enabled: !_generating,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _generate(),
            decoration: InputDecoration(
              labelText: 'Topic',
              hintText: 'sport, cooking, anime…',
              prefixIcon: const Icon(Icons.topic_rounded),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Level',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final level in DrillLevel.values)
                ChoiceChip(
                  key: ValueKey('custom-drill-level-${level.id}'),
                  label: Text(level.label),
                  selected: _level == level,
                  onSelected: _generating
                      ? null
                      : (selected) {
                          if (selected) setState(() => _level = level);
                        },
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (_generating)
            Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Generating your lesson…',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('custom-drill-cancel'),
                  onPressed: _cancelGeneration,
                  child: const Text('Cancel'),
                ),
              ],
            )
          else
            SizedBox(
              height: 48,
              child: FilledButton.icon(
                key: const ValueKey('custom-drill-generate'),
                onPressed: _generate,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: const Text(
                  'Generate drills',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.control),
                  ),
                ),
              ),
            ),
          if (steps.isNotEmpty || _generationError != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final step in steps) step,
                  if (_generationError != null)
                    Padding(
                      padding: EdgeInsets.only(top: steps.isEmpty ? 0 : 6),
                      child: Text(
                        _generationError!,
                        key: const ValueKey('custom-drill-generation-error'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (showPartialPlay) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 44,
              child: OutlinedButton.icon(
                key: const ValueKey('custom-drill-play-partial'),
                onPressed: () => _startResource(partial.resource),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play available word drills'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.update, required this.cs});
  final DrillStepUpdate update;
  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    final success =
        (Theme.of(context).extension<AppSemanticColors>() ??
                AppSemanticColors.light)
            .suggest;
    final icon = switch (update.state) {
      DrillGenStepState.running => SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary),
      ),
      DrillGenStepState.ok => Icon(
        Icons.check_circle_rounded,
        size: 18,
        color: success,
      ),
      DrillGenStepState.failed => Icon(
        Icons.cancel_rounded,
        size: 18,
        color: cs.error,
      ),
    };
    final detail = update.detail;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: icon),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  update.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: update.state == DrillGenStepState.failed
                        ? cs.error
                        : cs.onSurface,
                  ),
                ),
                if (detail != null && detail.trim().isNotEmpty)
                  Text(
                    detail,
                    style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ResourceCard extends StatelessWidget {
  const _ResourceCard({
    super.key,
    required this.resource,
    required this.onTap,
    this.onDelete,
  });
  final DrillResource resource;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sentenceCount = resource.sentences.length;
    final subtitle =
        '${resource.words.length} words · '
        '${sentenceCount == 0 ? 'words only' : '$sentenceCount sentences'} · '
        '${resource.level.label}';
    final premade = resource.source == DrillResourceSource.premade;
    return Material(
      color: cs.surface,
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.card),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: premade ? cs.primaryContainer : cs.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  premade
                      ? Icons.menu_book_rounded
                      : Icons.auto_awesome_rounded,
                  size: 22,
                  color: premade
                      ? cs.onPrimaryContainer
                      : cs.onSecondaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      resource.topic,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (onDelete != null)
                IconButton(
                  key: ValueKey(
                    'custom-drill-delete-${resource.topic}-${resource.level.id}',
                  ),
                  tooltip: 'Delete ${resource.topic}',
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                  onPressed: onDelete,
                ),
              Icon(Icons.play_arrow_rounded, color: cs.primary, size: 28),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Text(
        message,
        style: TextStyle(fontSize: 13, color: cs.onErrorContainer),
      ),
    );
  }
}

String _capitalize(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
