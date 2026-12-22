// CustomDrill mini app — premade lessons, "Learn from cards", or type any
// topic; generate locally with small chained tools and play Duolingo-style
// drills with intro, lookup, TTS, feedback sounds and selectable drill types.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/brain/llm_client.dart';
import '../../core/lang/pair_config.dart';
import '../../core/storage/app_storage.dart';
import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';
import '../chat/app_toast.dart';
import '../lookup/word_resolver.dart';
import '../srs/deck_page.dart';
import '../srs/srs_card.dart';
import '../srs/srs_store.dart';
import 'custom_drill_engine.dart';
import 'custom_drill_generator.dart';
import 'custom_drill_player.dart';
import 'custom_drill_premade.dart';
import 'custom_drill_resource.dart';
import 'custom_drill_sounds.dart';
import 'custom_drill_store.dart';

const String kCustomDrillKindsConfigKey = 'customDrillDrills';
const int kCardLessonMinWords = 4;
const int kCardLessonMaxWords = 8;

class CustomDrillPage extends StatefulWidget {
  const CustomDrillPage({
    super.key,
    this.storageRoot,
    this.settingsEpoch,
    required this.client,
    this.pair,
    this.lookupResolver,
    this.onSpeak,
    this.onFeedbackSound,
    this.onOverlayOpenChanged,
    this.onOpenGlobalSettings,
    this.generator,
    this.premadeLoader,
    this.store,
    this.srsStore,
  });

  final String? storageRoot;
  final ValueNotifier<int>? settingsEpoch;

  /// Shared app LLM client (local or the user's chosen online provider).
  final LlmClient client;

  /// Test seam. In the app the pair is read from config.
  final LanguagePair? pair;

  /// Active-pair lookup resolver shared from the main app.
  final WordResolver? lookupResolver;

  /// TTS callback shared from the main app's SpeechService.
  final DrillSpeak? onSpeak;

  /// Test seam: feedback correct/wrong sound.
  final void Function(bool correct)? onFeedbackSound;

  /// Hides the floating shell switcher while a lesson is being played.
  final ValueChanged<bool>? onOverlayOpenChanged;

  final Future<void> Function()? onOpenGlobalSettings;

  /// Test seam for content generation.
  final DrillGenerator? generator;

  /// Test seam for bundled premade resources.
  final Future<List<DrillResource>> Function()? premadeLoader;

  /// Test seam for the generated-resource cache.
  final CustomDrillStore? store;

  /// Test seam for the shared deck database.
  final SrsStore? srsStore;

  @override
  State<CustomDrillPage> createState() => _CustomDrillPageState();
}

class _CustomDrillPageState extends State<CustomDrillPage> {
  AppStorage? _storage;
  CustomDrillStore? _store;
  SrsStore? _srs;
  bool _ownsSrs = false;
  LanguagePair _pair = const LanguagePair(target: 'ja', native_: 'en');
  bool _ready = false;
  String? _bootError;

  List<DrillResource> _premade = const [];
  List<DrillResource> _generatedAll = const [];
  DrillSession? _activeSession;
  int _sessionKey = 0;
  Set<String> _cardLessonWords = {};

  Set<DrillKind> _enabledKinds = kAllDrillKinds.toSet();
  final ValueNotifier<int> _createSheetTick = ValueNotifier<int>(0);
  final ValueNotifier<bool> _cardsProgressOpen = ValueNotifier<bool>(false);

  final TextEditingController _topicController = TextEditingController();
  DrillLevel _level = DrillLevel.easy;
  bool _generating = false;
  CancelToken? _genCancel;
  final Map<String, DrillStepUpdate> _stepUpdates = {};
  String? _generationError;
  DrillGenerationOutcome? _lastOutcome;

  DrillSounds? _sounds;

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
  void setState(VoidCallback fn) {
    super.setState(fn);
    // Keep any open creation/progress sheet in sync with generation state.
    _createSheetTick.value++;
  }

  @override
  void dispose() {
    widget.settingsEpoch?.removeListener(_onSettingsChanged);
    _genCancel?.cancel();
    _topicController.dispose();
    _createSheetTick.dispose();
    _cardsProgressOpen.dispose();
    unawaited(_sounds?.dispose());
    _closeSrs();
    super.dispose();
  }

  void _closeSrs() {
    if (_ownsSrs) {
      try {
        _srs?.close();
      } catch (_) {}
    }
    _srs = null;
    _ownsSrs = false;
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
      final kinds = _readEnabledKinds(cfg);
      if (widget.srsStore != null) {
        _srs = widget.srsStore;
        _ownsSrs = false;
      } else {
        _closeSrs();
        try {
          _srs = SrsStore.open('${_storage!.path}/srs.db');
          _ownsSrs = true;
        } catch (_) {
          _srs = null;
          _ownsSrs = false;
        }
      }
      if (!mounted) return;
      setState(() {
        _pair = pair;
        _store = store;
        _premade = premade;
        _generatedAll = generated;
        _enabledKinds = kinds;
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

  Set<DrillKind> _readEnabledKinds(Map<String, dynamic>? cfg) {
    final raw = cfg?[kCustomDrillKindsConfigKey];
    if (raw is! List) return kAllDrillKinds.toSet();
    final parsed = <DrillKind>{};
    for (final item in raw) {
      final kind = DrillKind.fromId(item?.toString());
      if (kind != null) parsed.add(kind);
    }
    return parsed.isEmpty ? kAllDrillKinds.toSet() : parsed;
  }

  void _persistEnabledKinds() {
    final storage = _storage;
    if (storage == null) return;
    try {
      final file = storage.configFile();
      Map<String, dynamic> cfg = {};
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map<String, dynamic>) cfg = decoded;
      } catch (_) {}
      cfg[kCustomDrillKindsConfigKey] = [
        for (final k in kAllDrillKinds)
          if (_enabledKinds.contains(k)) k.id,
      ];
      final scratch = File('${file.path}.tmp');
      scratch.writeAsStringSync(jsonEncode(cfg), flush: true);
      if (file.existsSync()) file.deleteSync();
      scratch.renameSync(file.path);
    } catch (_) {}
  }

  List<DrillResource> get _premadeForPair =>
      _premade.where((r) => r.matchesPair(_pair)).toList();
  List<DrillResource> get _generatedForPair =>
      _generatedAll.where((r) => r.matchesPair(_pair)).toList();

  /// Generated rounds grouped by topic+level: the UI shows one topic card,
  /// never "anime2"; the rounds live inside that topic.
  List<_GeneratedTopic> get _generatedTopics {
    final groups = <String, _GeneratedTopic>{};
    for (final r in _generatedForPair) {
      final key = '${r.level.id}|${r.topic.toLowerCase()}';
      groups
          .putIfAbsent(key, () => _GeneratedTopic(r.topic, r.level))
          .rounds
          .add(r);
    }
    final out = groups.values.toList();
    for (final g in out) {
      g.rounds.sort((a, b) => a.round.compareTo(b.round));
    }
    out.sort((a, b) {
      final ar = a.rounds.last;
      final br = b.rounds.last;
      return br.round.compareTo(ar.round);
    });
    return out;
  }

  _GeneratedTopic? _topicGroupFor(String topic, DrillLevel level) {
    final lower = topic.trim().toLowerCase();
    for (final g in _generatedTopics) {
      if (g.level == level && g.topic.toLowerCase() == lower) return g;
    }
    return null;
  }

  void _openGeneratedTopic(_GeneratedTopic group) {
    if (!group.showSelector) {
      _startResource(group.latest);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (sheetContext) => _centeredDialog(
        sheetContext,
        _TopicRoundsSheet(
          group: group,
          onClose: () => Navigator.pop(sheetContext),
          onPlay: (resource) {
            Navigator.pop(sheetContext);
            if (mounted) _startResource(resource);
          },
          onLearnMore: () {
            Navigator.pop(sheetContext);
            if (mounted) _generateNextRound(group);
          },
        ),
      ),
    );
  }

  /// Cards added elsewhere (lookup, file import, etc.). CustomDrill's own
  /// auto-added cards live in `custom_drill` and must not appear in "Learn
  /// from cards" — they already have their dedicated lesson drills.
  List<SrsCard> _deckCardsForPair() {
    final srs = _srs;
    if (srs == null) return const [];
    try {
      return srs
          .allCards()
          .where(
            (c) =>
                c.languageCode == _pair.target &&
                c.category == SrsCardCategory.vocabulary &&
                c.expression.trim().isNotEmpty,
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _openStudyCards() async {
    final srs = _srs;
    if (srs == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeckPage(
          store: srs,
          languageCode: _pair.target,
          lookupResolver: widget.lookupResolver,
          onSpeakWord: (word, languageCode) async {
            await widget.onSpeak?.call(word, languageCode);
          },
        ),
      ),
    );
  }

  bool _startResource(DrillResource resource, {List<String>? cardWords}) {
    final session = buildDrillSession(resource, enabledKinds: _enabledKinds);
    if (session.exercises.isEmpty) {
      showAppToast(
        context,
        'No drills of the selected types could be built for this lesson',
        icon: Icons.info_outline_rounded,
      );
      return false;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _sessionKey++;
      _activeSession = session;
      _cardLessonWords = {
        if (cardWords != null)
          for (final w in cardWords) w.trim().toLowerCase(),
      };
    });
    widget.onOverlayOpenChanged?.call(true);
    return true;
  }

  void _exitSession() {
    setState(() {
      _activeSession = null;
      _cardLessonWords = {};
      _stepUpdates.clear();
      _lastOutcome = null;
      _generationError = null;
    });
    widget.onOverlayOpenChanged?.call(false);
  }

  Future<void> _deleteGenerated(DrillResource resource) async {
    final store = _store;
    if (store == null) return;
    await store.deleteTopic(_pair, resource.level, resource.topic);
    final list = await store.loadGenerated();
    if (!mounted) return;
    setState(() => _generatedAll = list);
  }

  void _onStep(DrillStepUpdate update) {
    if (!mounted) return;
    setState(() => _stepUpdates[update.id] = update);
  }

  Future<void> _openCreateSheet() async {
    BuildContext? sheetContext;
    await showDialog<void>(
      context: context,
      barrierDismissible: !_generating,
      builder: (ctx) {
        sheetContext = ctx;
        return AnimatedBuilder(
          animation: _createSheetTick,
          builder: (context, _) => _centeredDialog(
            context,
            SingleChildScrollView(
              child: _CreateLessonSheet(
                topicController: _topicController,
                level: _level,
                generating: _generating,
                steps: _stepUpdates.values.toList(),
                error: _generationError,
                lastOutcome: _lastOutcome,
                onLevelChanged: (level) => setState(() => _level = level),
                onGenerate: (topic) => _generate(
                  topic,
                  onStartLesson: () => _popSheet(sheetContext),
                ),
                onCancel: _cancelGeneration,
                onPlayPartial: () {
                  final partial = _lastOutcome;
                  _popSheet(sheetContext);
                  if (partial != null && mounted) {
                    _startResource(partial.resource);
                  }
                },
                onClose: () => _popSheet(sheetContext),
              ),
            ),
          ),
        );
      },
    );
  }

  void _popSheet(BuildContext? sheetContext) {
    if (sheetContext != null && sheetContext.mounted) {
      Navigator.pop(sheetContext);
    }
  }

  /// Centered, fixed-width subpage dialog (matching TextTutor's import
  /// dialogs) instead of a bottom drawer.
  Widget _centeredDialog(BuildContext context, Widget child) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 480,
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: child,
    ),
  );

  Future<void> _generate(String topic, {VoidCallback? onStartLesson}) async {
    if (_generating) return;
    if (topic.isEmpty) {
      showAppToast(context, 'Type a topic first', icon: Icons.edit_outlined);
      return;
    }
    if (_enabledKinds.isEmpty) {
      showAppToast(
        context,
        'Choose at least one drill type',
        icon: Icons.info_outline_rounded,
      );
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
      var resource = outcome.resource;
      final existing = _topicGroupFor(resource.topic, resource.level);
      if (existing != null) {
        final nextRound =
            existing.rounds
                .map((r) => r.round)
                .fold<int>(1, (a, b) => a > b ? a : b) +
            1;
        resource = resource.copyWith(round: nextRound);
      }
      final storedOutcome = DrillGenerationOutcome(
        resource: resource,
        steps: outcome.steps,
      );
      if (store != null) await store.saveGenerated(resource);
      final list = store == null ? _generatedAll : await store.loadGenerated();
      if (!mounted) return;
      setState(() {
        _generating = false;
        _genCancel = null;
        _generatedAll = list;
        _lastOutcome = storedOutcome;
      });
      if (outcome.allOk) {
        onStartLesson?.call();
        if (mounted) _startResource(resource);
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

  // ------------------------------------------------------- drill selection

  Future<void> _openDrillMenu() async {
    await showDialog<void>(
      context: context,
      builder: (sheetContext) => _centeredDialog(
        sheetContext,
        StatefulBuilder(
          builder: (context, setSheetState) {
            void toggle(DrillKind kind, bool selected) {
              if (!selected && _enabledKinds.length <= 1) {
                showAppToast(
                  context,
                  'Keep at least one drill type on',
                  icon: Icons.info_outline_rounded,
                );
                return;
              }
              setState(() {
                if (selected) {
                  _enabledKinds.add(kind);
                } else {
                  _enabledKinds.remove(kind);
                }
              });
              setSheetState(() {});
              _persistEnabledKinds();
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Choose drills',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton(
                          key: const ValueKey('drill-menu-all'),
                          onPressed: () {
                            setState(
                              () => _enabledKinds = kAllDrillKinds.toSet(),
                            );
                            setSheetState(() {});
                            _persistEnabledKinds();
                          },
                          child: const Text('All on'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Default is every drill type. Turn off any you do not want '
                      'in your lessons.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final kind in kAllDrillKinds)
                              CheckboxListTile(
                                key: ValueKey('drill-kind-${kind.id}'),
                                value: _enabledKinds.contains(kind),
                                onChanged: (v) => toggle(kind, v ?? false),
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: Text(
                                  kind.label,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  kind.description,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 44,
                      child: FilledButton(
                        key: const ValueKey('drill-menu-done'),
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('Done'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ------------------------------------------------------- learn from cards

  Future<void> _openCardsPicker() async {
    final cards = _deckCardsForPair();
    if (cards.isEmpty) {
      showAppToast(
        context,
        'No ${LanguagePair.nameOf(_pair.target)} cards in your deck yet',
        icon: Icons.style_rounded,
      );
      return;
    }
    final store = _store;
    final stats = store == null
        ? <String, DrillCardStat>{}
        : await store.loadCardStats();
    if (!mounted) return;
    final picked = await showDialog<List<SrsCard>>(
      context: context,
      builder: (sheetContext) => _centeredDialog(
        sheetContext,
        _CardPickerSheet(cards: cards, stats: stats, pair: _pair),
      ),
    );
    if (picked == null || !mounted) return;
    await _startCardsLesson(picked);
  }

  Future<void> _startCardsLesson(List<SrsCard> selected) async {
    if (_generating) return;
    if (_enabledKinds.isEmpty) {
      showAppToast(
        context,
        'Choose at least one drill type',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    final store = _store;
    final stats = store == null
        ? <String, DrillCardStat>{}
        : await store.loadCardStats();
    if (!mounted) return;
    final chosen = pickCardsForRotation(
      items: selected,
      stats: stats,
      keyOf: (c) => drillCardStatKey(_pair, c.expression),
      limit: kCardLessonMaxWords,
    );
    final words = <DrillWord>[];
    final contextSentences = <String>[];
    final chosenExpressions = <String>[];
    for (final card in chosen) {
      final expression = card.expression.trim();
      final meaning = _meaningFromCard(card);
      if (expression.isEmpty || meaning.isEmpty) continue;
      words.add(
        DrillWord(
          word: expression,
          meaning: meaning,
          pos: _guessPos(expression, meaning, _pair.target),
          reading: card.reading.trim(),
        ),
      );
      chosenExpressions.add(expression);
      final ctx = card.contextSentence.trim();
      if (ctx.isNotEmpty && !contextSentences.contains(ctx)) {
        contextSentences.add(ctx);
      }
    }
    if (words.length < kCardLessonMinWords) {
      showAppToast(
        context,
        'Pick at least $kCardLessonMinWords cards with meanings',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    _cardsProgressOpen.value = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _centeredDialog(
        ctx,
        _CardsProgressWatcher(
          visible: _cardsProgressOpen,
          tick: _createSheetTick,
          steps: _stepUpdates.values.toList(),
          error: _generationError,
          onCancel: _cancelGeneration,
        ),
      ),
    );
    final token = CancelToken();
    setState(() {
      _generating = true;
      _generationError = null;
      _lastOutcome = null;
      _stepUpdates.clear();
      _genCancel = token;
      _stepUpdates['cards'] = DrillStepUpdate(
        id: 'cards',
        label: 'Reading cards',
        state: DrillGenStepState.ok,
        detail: '${words.length} words',
      );
    });
    final generator =
        widget.generator ?? LlmDrillGenerator(client: widget.client);
    try {
      final outcome = await generator.generateFromWords(
        topic: 'Your cards',
        level: _level,
        pair: _pair,
        words: words,
        contextSentences: contextSentences,
        onUpdate: _onStep,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) {
        _cardsProgressOpen.value = false;
        return;
      }
      setState(() {
        _generating = false;
        _genCancel = null;
        _lastOutcome = outcome;
      });
      _cardsProgressOpen.value = false;
      final started = _startResource(
        outcome.resource,
        cardWords: chosenExpressions,
      );
      if (started) {
        if (store != null) {
          await store.markCardsUsed(_pair, chosenExpressions);
        }
        if (!mounted) return;
        if (outcome.sentencesFailed) {
          showAppToast(
            context,
            'Sentences failed — word drills are ready',
            icon: Icons.info_outline_rounded,
          );
        }
      } else if (!mounted) {
        return;
      } else {
        setState(() {
          _generationError =
              'No drills of the selected types could be built from these cards';
        });
      }
    } on LlmCancelledException {
      _cardsProgressOpen.value = false;
      if (!mounted) return;
      setState(() {
        _generating = false;
        _genCancel = null;
        _stepUpdates.clear();
        _generationError = null;
        _lastOutcome = null;
      });
    } catch (e) {
      _cardsProgressOpen.value = false;
      if (!mounted) return;
      setState(() {
        _generating = false;
        _genCancel = null;
        _generationError = e is DrillGenerationException
            ? '${_capitalize(e.part)} failed: ${e.message}'
            : 'Could not generate this cards lesson: $e';
      });
      showAppToast(
        context,
        'Generation failed',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  String _meaningFromCard(SrsCard card) {
    final parts = card.glossesJson.split('|');
    for (final part in parts) {
      final cleaned = part.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (cleaned.isNotEmpty) return cleaned;
    }
    return '';
  }

  String _guessPos(String word, String meaning, String targetLang) {
    final lower = meaning.toLowerCase().trim();
    if (word.contains(' ')) return 'expression';
    if (lower.startsWith('to ')) return 'verb';
    if (lower.endsWith('ly')) return 'adverb';
    if (targetLang == 'ja') {
      final runes = word.runes.toList();
      if (runes.isNotEmpty) {
        final last = String.fromCharCode(runes.last);
        if ('うくぐすつぬぶむる'.contains(last)) return 'verb';
        if (last == 'い') return 'adjective';
      }
    }
    return 'noun';
  }

  void _onMissedWord(String word) {
    final key = word.trim().toLowerCase();
    if (key.isEmpty || !_cardLessonWords.contains(key)) return;
    final store = _store;
    if (store == null) return;
    unawaited(store.markCardMissed(_pair, word));
  }

  Future<void> _generateNextRound(_GeneratedTopic group) async {
    if (_generating) return;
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
      final nextRound =
          group.rounds
              .map((r) => r.round)
              .fold<int>(1, (a, b) => a > b ? a : b) +
          1;
      final previousWords = [...group.latest.words];
      final avoidWords = <String>[];
      final avoidSentences = <String>[];
      for (final r in group.rounds) {
        for (final w in r.words) {
          if (!avoidWords.contains(w.word)) avoidWords.add(w.word);
        }
        for (final s in r.sentences) {
          if (!avoidSentences.contains(s.target)) avoidSentences.add(s.target);
        }
      }
      final outcome = await generator.generateNextRound(
        topic: group.topic,
        level: group.level,
        pair: _pair,
        previousWords: previousWords,
        avoidWords: avoidWords,
        avoidSentences: avoidSentences,
        round: nextRound,
        onUpdate: _onStep,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      if (!outcome.allOk) {
        setState(() {
          _generating = false;
          _genCancel = null;
          _lastOutcome = outcome;
        });
        final failed = outcome.failedStep;
        showAppToast(
          context,
          failed == null
              ? 'Could not finish the new round'
              : '${failed.label} failed — try again',
          icon: Icons.info_outline_rounded,
        );
        return;
      }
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
      _startResource(outcome.resource);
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
            : 'Could not generate the new round: $e';
      });
      showAppToast(
        context,
        'Generation failed',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _onLessonCompleted(DrillResource resource) async {
    // Add this lesson's words to the shared SRS deck under the CustomDrill
    // category (skipping words already in the deck).
    final srs = _srs;
    var added = 0;
    if (srs != null) {
      try {
        for (final word in resource.words) {
          final expression = word.word.trim();
          final meaning = word.meaning.trim();
          if (expression.isEmpty || meaning.isEmpty) continue;
          if (srs.findByExpression(expression) != null) continue;
          var context = '';
          for (final s in resource.sentences) {
            if (s.target.contains(expression)) {
              context = s.target;
              break;
            }
          }
          srs.insertCard(
            expression: expression,
            reading: word.reading.trim(),
            glossesJson: meaning,
            contextSentence: context,
            nowMs: DateTime.now().millisecondsSinceEpoch,
            languageCode: resource.targetLang,
            category: SrsCardCategory.customDrill,
          );
          added++;
        }
      } catch (_) {}
    }

    if (resource.source == DrillResourceSource.generated) {
      final store = _store;
      if (store != null) {
        await store.markCompleted(resource);
        final list = await store.loadGenerated();
        if (mounted) setState(() => _generatedAll = list);
      }
    }
    if (added > 0 && mounted) {
      showAppToast(
        context,
        'Added $added ${added == 1 ? 'word' : 'words'} to your cards',
        icon: Icons.style_rounded,
      );
    }
  }

  void _playFeedbackSound(bool correct) {
    final injected = widget.onFeedbackSound;
    if (injected != null) {
      injected(correct);
      return;
    }
    final sounds = _sounds ??= DrillSounds();
    unawaited(sounds.play(correct));
  }

  // -------------------------------------------------------------- build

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
            ? CustomDrillPlayer(
                key: ValueKey('custom-drill-player-$_sessionKey'),
                session: session,
                onExit: _exitSession,
                lookupResolver: widget.lookupResolver,
                speak: widget.onSpeak,
                onFeedbackSound: _playFeedbackSound,
                onMissedWord: _onMissedWord,
                onCompleted: () => _onLessonCompleted(session.resource),
                onLearnDeeper: () {
                  final resource = session.resource;
                  final group =
                      _topicGroupFor(resource.topic, resource.level) ??
                      (_GeneratedTopic(resource.topic, resource.level)
                        ..rounds.add(resource));
                  _generateNextRound(group);
                },
                learnDeeperBusy: _generating,
                srsStore: _srs,
              )
            : _buildStartScreen(context, cs),
      ),
    );
  }

  Widget _buildStartScreen(BuildContext context, ColorScheme cs) {
    final premade = _premadeForPair;
    final generated = _generatedTopics;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('custom-drill-cards-button'),
                  tooltip: 'Card decks',
                  icon: const Icon(Icons.style_rounded, size: 20),
                  onPressed: _openStudyCards,
                ),
                const Spacer(),
                IconButton(
                  key: const ValueKey('custom-drill-choose-drills'),
                  tooltip: 'Choose drills',
                  icon: const Icon(Icons.tune_rounded, size: 20),
                  onPressed: _openDrillMenu,
                ),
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
                      const SizedBox(height: 18),
                      if (_bootError != null) ...[
                        _ErrorCard(message: _bootError!),
                        const SizedBox(height: 14),
                      ],
                      _sectionTitle(cs, 'START'),
                      _CreateLessonButton(
                        key: const ValueKey('custom-drill-create-lesson'),
                        onTap: _openCreateSheet,
                      ),
                      const SizedBox(height: 10),
                      _LearnFromCardsCard(
                        key: const ValueKey('custom-drill-from-cards'),
                        cardCount: _deckCardsForPair().length,
                        onTap: _openCardsPicker,
                      ),
                      const SizedBox(height: 22),
                      _sectionTitle(
                        cs,
                        'Your generated lessons (${generated.length})',
                      ),
                      if (generated.isEmpty)
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(AppRadii.card),
                            border: Border.all(color: cs.outlineVariant),
                          ),
                          child: Text(
                            'No generated lessons yet. Tap “Create a lesson” '
                            'to make one from any topic.',
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final topic in generated) ...[
                          _ResourceCard(
                            key: ValueKey(
                              'custom-drill-generated-${topic.topic}-${topic.level.id}',
                            ),
                            resource: topic.latest,
                            subtitleOverride: topic.cardSubtitle,
                            onTap: () => _openGeneratedTopic(topic),
                            onDelete: () => _deleteGenerated(topic.latest),
                          ),
                          const SizedBox(height: 10),
                        ],
                      if (premade.isNotEmpty) ...[
                        const SizedBox(height: 22),
                        _sectionTitle(
                          cs,
                          'Premade lessons (${premade.length})',
                        ),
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
                      ],
                      const SizedBox(height: 14),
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
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.extension_rounded,
            size: 32,
            color: cs.onPrimaryContainer,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'CustomDrill',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Quick practice made from any topic',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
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
}

class _CreateLessonButton extends StatelessWidget {
  const _CreateLessonButton({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primaryContainer.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.card),
            border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: cs.primary,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Create a lesson',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Pick a topic and level — words, sentences, dialogue, story and more',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.primary),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreateLessonSheet extends StatelessWidget {
  const _CreateLessonSheet({
    required this.topicController,
    required this.level,
    required this.generating,
    required this.steps,
    required this.error,
    required this.lastOutcome,
    required this.onLevelChanged,
    required this.onGenerate,
    required this.onCancel,
    required this.onPlayPartial,
    required this.onClose,
  });

  final TextEditingController topicController;
  final DrillLevel level;
  final bool generating;
  final List<DrillStepUpdate> steps;
  final String? error;
  final DrillGenerationOutcome? lastOutcome;
  final ValueChanged<DrillLevel> onLevelChanged;
  final ValueChanged<String> onGenerate;
  final VoidCallback onCancel;
  final VoidCallback onPlayPartial;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final partial = lastOutcome;
    final showPartialPlay = partial != null && !partial.allOk && !generating;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Create a lesson',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  key: const ValueKey('custom-drill-create-close'),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: generating ? null : onClose,
                ),
              ],
            ),
            Text(
              'Pick a topic and level. The local AI builds words, sentences, a '
              'dialogue, a short story and verb forms — each step checked '
              'separately.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('custom-drill-topic-input'),
              controller: topicController,
              enabled: !generating,
              textInputAction: TextInputAction.done,
              onSubmitted: generating
                  ? null
                  : (_) => onGenerate(topicController.text.trim()),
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
                for (final option in DrillLevel.values)
                  ChoiceChip(
                    key: ValueKey('custom-drill-level-${option.id}'),
                    label: Text(option.label),
                    selected: level == option,
                    onSelected: generating
                        ? null
                        : (selected) {
                            if (selected) onLevelChanged(option);
                          },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (generating)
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
                    onPressed: onCancel,
                    child: const Text('Cancel'),
                  ),
                ],
              )
            else
              SizedBox(
                height: 48,
                child: FilledButton.icon(
                  key: const ValueKey('custom-drill-generate'),
                  onPressed: () => onGenerate(topicController.text.trim()),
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
            if (steps.isNotEmpty || error != null) ...[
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
                    for (final update in steps)
                      _StepRow(update: update, cs: cs),
                    if (error != null)
                      Padding(
                        padding: EdgeInsets.only(top: steps.isEmpty ? 0 : 6),
                        child: Text(
                          error!,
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
                  onPressed: onPlayPartial,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Play available word drills'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GenerationProgressSheet extends StatelessWidget {
  const _GenerationProgressSheet({
    required this.steps,
    required this.error,
    required this.onCancel,
  });

  final List<DrillStepUpdate> steps;
  final String? error;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Building your lesson',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Generating your lesson…',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  key: const ValueKey('custom-drill-cancel'),
                  onPressed: onCancel,
                  child: const Text('Cancel'),
                ),
              ],
            ),
            if (steps.isNotEmpty || error != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final update in steps)
                      _StepRow(update: update, cs: cs),
                    if (error != null)
                      Padding(
                        padding: EdgeInsets.only(top: steps.isEmpty ? 0 : 6),
                        child: Text(
                          error!,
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
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------- cards picker sheet

enum _CardFilter { all, newCards, again, hard, good, easy }

extension on _CardFilter {
  String get label => switch (this) {
    _CardFilter.all => 'All',
    _CardFilter.newCards => 'New',
    _CardFilter.again => 'Again',
    _CardFilter.hard => 'Hard',
    _CardFilter.good => 'Good',
    _CardFilter.easy => 'Easy',
  };

  bool matches(SrsCard card) => switch (this) {
    _CardFilter.all => true,
    _CardFilter.newCards => card.lastRating == null,
    _CardFilter.again => card.lastRating == SrsRating.again,
    _CardFilter.hard => card.lastRating == SrsRating.hard,
    _CardFilter.good => card.lastRating == SrsRating.good,
    _CardFilter.easy => card.lastRating == SrsRating.easy,
  };
}

/// Closes the card-lesson progress sheet as soon as generation finishes —
/// even if generation completed before the bottom sheet was first built.
class _CardsProgressWatcher extends StatefulWidget {
  const _CardsProgressWatcher({
    required this.visible,
    required this.tick,
    required this.steps,
    required this.error,
    required this.onCancel,
  });

  final ValueNotifier<bool> visible;
  final ValueNotifier<int> tick;
  final List<DrillStepUpdate> steps;
  final String? error;
  final VoidCallback onCancel;

  @override
  State<_CardsProgressWatcher> createState() => _CardsProgressWatcherState();
}

class _CardsProgressWatcherState extends State<_CardsProgressWatcher> {
  @override
  void initState() {
    super.initState();
    widget.visible.addListener(_closeIfDone);
    WidgetsBinding.instance.addPostFrameCallback((_) => _closeIfDone());
  }

  void _closeIfDone() {
    if (widget.visible.value || !mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isCurrent) Navigator.pop(context);
  }

  @override
  void dispose() {
    widget.visible.removeListener(_closeIfDone);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.tick,
    builder: (context, _) => _GenerationProgressSheet(
      steps: widget.steps,
      error: widget.error,
      onCancel: widget.onCancel,
    ),
  );
}

class _CardPickerSheet extends StatefulWidget {
  const _CardPickerSheet({
    required this.cards,
    required this.stats,
    required this.pair,
  });
  final List<SrsCard> cards;
  final Map<String, DrillCardStat> stats;
  final LanguagePair pair;

  @override
  State<_CardPickerSheet> createState() => _CardPickerSheetState();
}

class _CardPickerSheetState extends State<_CardPickerSheet> {
  _CardFilter _filter = _CardFilter.all;
  late Set<int> _selected;

  @override
  void initState() {
    super.initState();
    _selected = {for (final c in widget.cards) c.id};
  }

  List<SrsCard> _visible() => widget.cards.where(_filter.matches).toList();

  String _statusLabel(SrsCard card) => switch (card.lastRating) {
    null => 'New',
    SrsRating.again => 'Again',
    SrsRating.hard => 'Hard',
    SrsRating.good => 'Good',
    SrsRating.easy => 'Easy',
  };

  void _start() {
    final picked = widget.cards.where((c) => _selected.contains(c.id)).toList();
    if (picked.length < kCardLessonMinWords) return;
    Navigator.pop(context, picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final visible = _visible();
    final count = _selected.length;
    final shownCount = min(count, kCardLessonMaxWords);
    final canStart = count >= kCardLessonMinWords;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Learn from cards',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  key: const ValueKey('cards-close'),
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Text(
              'Pick words from your deck. Choose 4–$kCardLessonMaxWords now; '
              'if you pick more than $kCardLessonMaxWords, the rest stay for '
              'later runs. Missed words come back first next time.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final filter in _CardFilter.values) ...[
                    ChoiceChip(
                      key: ValueKey('cards-filter-${filter.name}'),
                      label: Text(filter.label),
                      selected: _filter == filter,
                      onSelected: (_) => setState(() => _filter = filter),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  '$count selected',
                  key: const ValueKey('cards-selected-count'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                TextButton(
                  key: const ValueKey('cards-select-all'),
                  onPressed: () => setState(() {
                    for (final c in visible) {
                      _selected.add(c.id);
                    }
                  }),
                  child: const Text('Select shown'),
                ),
                TextButton(
                  key: const ValueKey('cards-clear'),
                  onPressed: () => setState(() {
                    for (final c in visible) {
                      _selected.remove(c.id);
                    }
                  }),
                  child: const Text('Clear'),
                ),
              ],
            ),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: visible.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No cards in this group.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: visible.length,
                        itemBuilder: (context, i) {
                          final card = visible[i];
                          final selected = _selected.contains(card.id);
                          return CheckboxListTile(
                            key: ValueKey('cards-pick-${card.id}'),
                            value: selected,
                            onChanged: (v) => setState(() {
                              if (v == true) {
                                _selected.add(card.id);
                              } else {
                                _selected.remove(card.id);
                              }
                            }),
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(
                              card.expression,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              '${card.glossesJson.split('|').first.trim()}'
                              '${card.contextSentence.trim().isNotEmpty ? ' · ${card.contextSentence.trim()}' : ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            secondary: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _statusLabel(card),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 48,
              child: FilledButton(
                key: const ValueKey('cards-start-button'),
                onPressed: canStart ? _start : null,
                child: Text(
                  canStart
                      ? (count > kCardLessonMaxWords
                            ? 'Start drills ($shownCount of $count words)'
                            : 'Start drills ($count words)')
                      : 'Pick at least $kCardLessonMinWords words',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LearnFromCardsCard extends StatelessWidget {
  const _LearnFromCardsCard({
    super.key,
    required this.cardCount,
    required this.onTap,
  });
  final int cardCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primaryContainer.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.card),
            border: Border.all(color: cs.primary.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.style_rounded, color: cs.primary, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Learn from cards',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      cardCount == 0
                          ? 'No words in your deck for this language yet'
                          : '$cardCount words in your deck · pick some or a review group',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.primary),
            ],
          ),
        ),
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
    this.subtitleOverride,
  });
  final DrillResource resource;
  final VoidCallback onTap;
  final VoidCallback? onDelete;
  final String? subtitleOverride;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sentenceCount = resource.sentences.length;
    final subtitle =
        subtitleOverride ??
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

class _GeneratedTopic {
  _GeneratedTopic(this.topic, this.level);
  final String topic;
  final DrillLevel level;
  final List<DrillResource> rounds = [];

  DrillResource get latest => rounds.last;

  bool get showSelector => rounds.length > 1 || rounds.any((r) => r.completed);

  String get cardSubtitle {
    final r = latest;
    final s = r.sentences.length;
    final base =
        '${r.words.length} words · '
        '${s == 0 ? 'words only' : '$s sentences'} · ${r.level.label}';
    if (rounds.length > 1) return '$base · ${rounds.length} rounds';
    return base;
  }
}

class _TopicRoundsSheet extends StatelessWidget {
  const _TopicRoundsSheet({
    required this.group,
    required this.onClose,
    required this.onPlay,
    required this.onLearnMore,
  });

  final _GeneratedTopic group;
  final VoidCallback onClose;
  final void Function(DrillResource resource) onPlay;
  final VoidCallback onLearnMore;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rounds = [...group.rounds]
      ..sort((a, b) => a.round.compareTo(b.round));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    group.topic,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  key: const ValueKey('topic-rounds-close'),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Pick a drill to practise again, or deepen this topic.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 46,
              child: FilledButton.icon(
                key: const ValueKey('topic-learn-again'),
                onPressed: () => onPlay(group.latest),
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: Text('Learn it again (Drill ${group.latest.round})'),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Drills',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: rounds.length,
                  itemBuilder: (context, i) {
                    final r = rounds[i];
                    return ListTile(
                      key: ValueKey('topic-round-${r.round}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.play_circle_outline_rounded,
                        color: cs.primary,
                      ),
                      title: Text(
                        'Drill ${r.round}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '${r.words.length} words · '
                        '${r.sentences.isEmpty ? 'words only' : '${r.sentences.length} sentences'} · '
                        '${r.completed ? 'Completed' : 'Not finished'}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onTap: () => onPlay(r),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 58,
              child: OutlinedButton(
                key: const ValueKey('topic-learn-more'),
                onPressed: onLearnMore,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add_circle_outline_rounded, size: 22),
                    const SizedBox(width: 10),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Learn deeper',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'create new tasks for this topic',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
