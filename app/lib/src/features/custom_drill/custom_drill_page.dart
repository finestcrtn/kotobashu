// CustomDrill mini app — premade lessons, "Learn from cards", or type any
// topic; generate locally with small chained tools and play Duolingo-style
// drills with intro, lookup, TTS, feedback sounds and selectable drill types.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/brain/llm_client.dart';
import '../../core/lang/pair_config.dart';
import '../../core/prompts/prompt_system.dart';
import '../../core/storage/app_storage.dart';
import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';
import '../chat/app_toast.dart';
import '../lookup/word_resolver.dart';
import '../srs/deck_page.dart';
import '../srs/srs_card.dart';
import '../srs/srs_store.dart';
import 'custom_drill_course.dart';
import 'custom_drill_engine.dart';
import 'custom_drill_generator.dart';
import 'custom_drill_player.dart';
import 'custom_drill_resource.dart';
import 'custom_drill_resume.dart';
import 'custom_drill_share.dart';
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
    this.exportFile,
    this.importFile,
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

  /// Test seams for share-file export/import (production uses file_picker).
  final Future<Uri?> Function(String fileName, Uint8List bytes)? exportFile;
  final Future<Uint8List?> Function()? importFile;

  @override
  State<CustomDrillPage> createState() => _CustomDrillPageState();
}

class _CustomDrillPageState extends State<CustomDrillPage> {
  AppStorage? _storage;
  CustomDrillStore? _store;
  SrsStore? _srs;
  bool _ownsSrs = false;
  LanguagePair _pair = const LanguagePair(target: 'ja', native_: 'en');
  PromptManager? _prompts;
  bool _ready = false;
  String? _bootError;

  List<DrillResource> _premade = const [];
  List<DrillResource> _generatedAll = const [];
  List<DrillCourse> _courses = const [];
  DrillSession? _activeSession;
  int _sessionKey = 0;
  int _activeSeed = 0;
  String _activeResumeKey = '';
  List<String> _activeEnabledKindIds = const [];
  DrillResumeState? _activeResumeState;
  Set<String> _cardLessonWords = {};

  Set<DrillKind> _enabledKinds = kAllDrillKinds.toSet();
  _CreateMode _createMode = _CreateMode.vocabulary;
  final ValueNotifier<int> _createSheetTick = ValueNotifier<int>(0);
  final ValueNotifier<bool> _cardsProgressOpen = ValueNotifier<bool>(false);

  final TextEditingController _topicController = TextEditingController();
  DrillLevel _level = DrillLevel.normal;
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
      _prompts = PromptManager(_storage!.path);
      await _prompts!.load();
      final store = widget.store ?? CustomDrillStore(_storage!.path);
      final premade =
          await (widget.premadeLoader ?? () async => const <DrillResource>[])();
      final generated = await store.loadGenerated();
      final courses = await store.loadCourses();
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
        _courses = courses;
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

  /// Standalone lessons (injected preset lessons + generated/imported ones),
  /// excluding lessons that belong to a course.
  List<DrillResource> get _standaloneForPair => [
    ..._premade,
    ..._generatedAll,
  ].where((r) => r.matchesPair(_pair) && r.courseId.isEmpty).toList();

  List<DrillCourse> get _coursesForPair =>
      _courses.where((c) => c.matchesPair(_pair)).toList();

  /// Lessons grouped by mode+topic+level: the UI shows one topic card, never
  /// "anime2"; the rounds live inside that topic.
  List<_GeneratedTopic> get _generatedTopics {
    final groups = <String, _GeneratedTopic>{};
    for (final r in _standaloneForPair) {
      final key = '${r.mode.id}|${r.level.id}|${r.topic.toLowerCase()}';
      groups
          .putIfAbsent(
            key,
            () => _GeneratedTopic(r.topic, r.level, r.mode),
          )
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

  List<_GeneratedTopic> get _vocabularyTopics =>
      _generatedTopics.where((g) => g.mode == DrillMode.vocabulary).toList();

  List<_GeneratedTopic> get _grammarTopics =>
      _generatedTopics.where((g) => g.mode == DrillMode.grammar).toList();

  _GeneratedTopic? _topicGroupFor(
    String topic,
    DrillLevel level,
    DrillMode mode,
  ) {
    final lower = topic.trim().toLowerCase();
    for (final g in _generatedTopics) {
      if (g.mode == mode &&
          g.level == level &&
          g.topic.toLowerCase() == lower) {
        return g;
      }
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

  Future<void> _openCourse(DrillCourse course) async {
    final lessons = _generatedAll.where((r) => r.courseId == course.id).toList()
      ..sort((a, b) => a.round.compareTo(b.round));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (sheetContext) => _centeredDialog(
        sheetContext,
        _CourseLessonsDialog(
          course: course,
          lessons: lessons,
          onClose: () => Navigator.pop(sheetContext),
          onPlay: (lesson) {
            Navigator.pop(sheetContext);
            if (mounted) _startResource(lesson);
          },
        ),
      ),
    );
  }

  DrillResource? _nextCourseLesson(DrillResource resource) {
    if (resource.courseId.isEmpty) return null;
    final nextNumber = resource.round + 1;
    for (final course in _courses) {
      if (course.id != resource.courseId) continue;
      if (nextNumber > course.lessonCount) return null;
      for (final lesson in _generatedAll) {
        if (lesson.courseId == resource.courseId &&
            lesson.round == nextNumber) {
          return lesson;
        }
      }
      return null;
    }
    return null;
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

  String _resourceKey(DrillResource resource, List<String>? cardWords) {
    final bytes = utf8.encode(
      jsonEncode([
        _pair.target,
        _pair.native_,
        resource.targetLang,
        resource.nativeLang,
        resource.mode.id,
        resource.source.id,
        resource.level.id,
        resource.courseId,
        resource.round,
        resource.topic,
        resource.words.map((w) => w.word).toList(),
        cardWords,
      ]),
    );
    return sha256.convert(bytes).toString().substring(0, 16);
  }

  Future<void> _onPlayerProgress(DrillResumeState state) async {
    _activeResumeState = state;
    await _store?.saveResume(state);
  }

  Future<void> _openShareDialog() async {
    final lessons = [..._standaloneForPair]
      ..sort((a, b) {
        final topicCmp = a.topic.toLowerCase().compareTo(b.topic.toLowerCase());
        if (topicCmp != 0) return topicCmp;
        final levelCmp = a.level.index.compareTo(b.level.index);
        if (levelCmp != 0) return levelCmp;
        return a.round.compareTo(b.round);
      });
    final courses = _coursesForPair;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _centeredDialog(
        ctx,
        _ShareDialog(
          lessons: lessons,
          courses: courses,
          onExportLesson: (lesson) {
            Navigator.pop(ctx);
            _exportLesson(lesson);
          },
          onExportCourse: (course) {
            Navigator.pop(ctx);
            _exportCourse(course);
          },
          onImport: () {
            Navigator.pop(ctx);
            _importLessons();
          },
          onClose: () => Navigator.pop(ctx),
        ),
      ),
    );
  }

  String _fileSlug(String text) {
    final slug = text
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final capped = slug.length > 28 ? slug.substring(0, 28) : slug;
    return capped.isEmpty ? 'item' : capped;
  }

  Future<bool> _saveShareFile(String fileName, String content) async {
    final bytes = utf8.encode(content);
    final Uri? saved = widget.exportFile != null
        ? await widget.exportFile!(fileName, bytes)
        : await FilePicker.saveFile(
            fileName: fileName,
            bytes: bytes,
            mimeType: 'application/json',
            dialogTitle: 'Export CustomDrill file',
          );
    return saved != null;
  }

  Future<void> _exportLesson(DrillResource lesson) async {
    final bundle = DrillShareBundle(lessons: [lesson], courses: const []);
    final name =
        'kotobashu_lesson_${lesson.targetLang}_${_fileSlug(lesson.topic)}.json';
    final saved = await _saveShareFile(name, bundle.encode());
    if (saved && mounted) {
      showAppToast(
        context,
        'Exported lesson “${lesson.topic}”',
        icon: Icons.ios_share_rounded,
      );
    }
  }

  Future<void> _exportCourse(DrillCourse course) async {
    final lessons = _generatedAll.where((r) => r.courseId == course.id).toList()
      ..sort((a, b) => a.round.compareTo(b.round));
    final bundle = DrillShareBundle(lessons: lessons, courses: [course]);
    final name =
        'kotobashu_course_${course.targetLang}_${_fileSlug(course.topic)}.json';
    final saved = await _saveShareFile(name, bundle.encode());
    if (saved && mounted) {
      showAppToast(
        context,
        'Exported course “${course.topic}” (${lessons.length} lessons)',
        icon: Icons.ios_share_rounded,
      );
    }
  }

  Future<void> _importLessons() async {
    final store = _store;
    if (store == null) return;
    Uint8List? bytes;
    if (widget.importFile != null) {
      bytes = await widget.importFile!();
    } else {
      final files = Platform.isAndroid
          ? await FilePicker.pickFiles(type: FileType.any)
          : await FilePicker.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['json'],
            );
      if (files.isNotEmpty) bytes = await files.first.readAsBytes();
    }
    if (bytes == null || bytes.isEmpty) return;
    DrillShareBundle? bundle;
    try {
      bundle = DrillShareBundle.decode(utf8.decode(bytes));
    } catch (_) {}
    if (bundle == null) {
      if (!mounted) return;
      showAppToast(
        context,
        'This file does not contain CustomDrill lessons',
        icon: Icons.error_outline_rounded,
      );
      return;
    }
    final result = await importIntoStore(store, bundle);
    final generated = await store.loadGenerated();
    final courses = await store.loadCourses();
    if (!mounted) return;
    setState(() {
      _generatedAll = generated;
      _courses = courses;
    });
    showAppToast(
      context,
      'Imported ${result.lessons} lessons and ${result.courses} courses',
      icon: Icons.download_rounded,
    );
  }

  Future<bool> _startResource(
    DrillResource resource, {
    List<String>? cardWords,
  }) async {
    final key = _resourceKey(resource, cardWords);
    final enabledIds = [
      for (final k in kAllDrillKinds)
        if (_enabledKinds.contains(k)) k.id,
    ];
    final saved = await _store?.loadResume();
    final canResume =
        saved != null &&
        saved.resourceKey == key &&
        saved.enabledKinds.join(',') == enabledIds.join(',');
    final seed = (saved != null && canResume)
        ? saved.seed
        : DateTime.now().millisecondsSinceEpoch;
    final session = buildDrillSession(
      resource,
      random: Random(seed),
      enabledKinds: _enabledKinds,
    );
    if (session.exercises.isEmpty) {
      if (!mounted) return false;
      showAppToast(
        context,
        'No drills of the selected types could be built for this lesson',
        icon: Icons.info_outline_rounded,
      );
      return false;
    }
    final resume =
        saved != null && canResume && (saved.index > 0 || saved.retryPhase)
        ? saved
        : DrillResumeState(
            resourceKey: key,
            seed: seed,
            enabledKinds: enabledIds,
            index: 0,
          );
    await _store?.saveResume(resume);
    if (!mounted) return false;
    FocusScope.of(context).unfocus();
    setState(() {
      _sessionKey++;
      _activeSession = session;
      _activeSeed = seed;
      _activeResumeKey = key;
      _activeEnabledKindIds = enabledIds;
      _activeResumeState = resume;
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

  Future<void> _deleteCourse(DrillCourse course) async {
    final store = _store;
    if (store == null) return;
    await store.deleteCourse(course.id);
    final generated = await store.loadGenerated();
    final courses = await store.loadCourses();
    if (!mounted) return;
    setState(() {
      _generatedAll = generated;
      _courses = courses;
    });
  }

  Future<void> _deleteGenerated(DrillResource resource) async {
    final store = _store;
    if (store == null) return;
    await store.deleteTopic(
      _pair,
      resource.level,
      resource.topic,
      mode: resource.mode,
    );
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
                mode: _createMode,
                generating: _generating,
                steps: _stepUpdates.values.toList(),
                error: _generationError,
                lastOutcome: _lastOutcome,
                onLevelChanged: (level) => setState(() => _level = level),
                onModeChanged: (mode) => setState(() => _createMode = mode),
                onGenerate: (topic) {
                  switch (_createMode) {
                    case _CreateMode.course:
                      _generateCourse(
                        topic,
                        onStartLesson: () => _popSheet(sheetContext),
                      );
                    case _CreateMode.grammar:
                      _generateGrammar(
                        topic,
                        onStartLesson: () => _popSheet(sheetContext),
                      );
                    case _CreateMode.vocabulary:
                      _generate(
                        topic,
                        onStartLesson: () => _popSheet(sheetContext),
                      );
                  }
                },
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

  Future<void> _generateCourse(
    String topic, {
    VoidCallback? onStartLesson,
  }) async {
    if (_generating) return;
    final clean = topic.trim();
    if (clean.isEmpty) {
      showAppToast(
        context,
        'Type a course topic first',
        icon: Icons.edit_outlined,
      );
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
        widget.generator ?? LlmDrillGenerator(client: widget.client, prompts: _prompts);
    final courseId = courseIdFor(clean, _level, _pair.target, _pair.native_);
    try {
      final outcome = await generator.generateCourse(
        topic: clean,
        level: _level,
        pair: _pair,
        courseId: courseId,
        onUpdate: _onStep,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final store = _store;
      if (store != null) {
        await store.saveCourse(outcome.course);
        for (final lesson in outcome.lessons) {
          await store.saveGenerated(lesson);
        }
      }
      final generated = store == null
          ? _generatedAll
          : await store.loadGenerated();
      final courses = store == null ? _courses : await store.loadCourses();
      if (!mounted) return;
      setState(() {
        _generating = false;
        _genCancel = null;
        _generatedAll = generated;
        _courses = courses;
      });
      onStartLesson?.call();
      if (outcome.lessons.isNotEmpty && mounted) {
        _startResource(outcome.lessons.first);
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
            : 'Could not create this course: $e';
      });
      showAppToast(
        context,
        'Course creation failed',
        icon: Icons.error_outline_rounded,
      );
    }
  }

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
        widget.generator ?? LlmDrillGenerator(client: widget.client, prompts: _prompts);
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
      final existing = _topicGroupFor(
        resource.topic,
        resource.level,
        DrillMode.vocabulary,
      );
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

  Future<void> _generateGrammar(
    String topic, {
    VoidCallback? onStartLesson,
    _GeneratedTopic? roundGroup,
  }) async {
    if (_generating) return;
    if (topic.isEmpty) {
      showAppToast(
        context,
        'Type a grammar topic first',
        icon: Icons.edit_outlined,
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
        widget.generator ?? LlmDrillGenerator(client: widget.client, prompts: _prompts);
    final existing = roundGroup ?? _topicGroupFor(topic, DrillLevel.normal, DrillMode.grammar);
    final nextRound = existing == null
        ? 1
        : existing.rounds
                .map((r) => r.round)
                .fold<int>(1, (a, b) => a > b ? a : b) +
            1;
    final avoidSentences = <String>[
      if (existing != null)
        for (final r in existing.rounds)
          for (final line in r.sentences) line.target,
    ];
    try {
      final outcome = await generator.generateGrammar(
        topic: topic,
        pair: _pair,
        avoidSentences: avoidSentences,
        round: nextRound,
        onUpdate: _onStep,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      final store = _store;
      var resource = outcome.resource;
      if (existing == null && store != null) {
        // A second lesson with the same topic becomes the next round.
        final cached = await store.loadGenerated(pair: _pair);
        final duplicate = cached.any(
          (r) =>
              r.mode == DrillMode.grammar &&
              r.topic.toLowerCase() == resource.topic.toLowerCase(),
        );
        if (duplicate) resource = resource.copyWith(round: nextRound);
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
              ? 'Grammar lesson created with a missing part'
              : '${failed.label} failed — try again',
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
            : 'Could not generate this grammar lesson: $e';
      });
      showAppToast(
        context,
        'Grammar generation failed',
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
        widget.generator ?? LlmDrillGenerator(client: widget.client, prompts: _prompts);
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
      final started = await _startResource(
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
    if (group.mode == DrillMode.grammar) {
      await _generateGrammar(group.topic, roundGroup: group);
      return;
    }
    final token = CancelToken();
    setState(() {
      _generating = true;
      _generationError = null;
      _lastOutcome = null;
      _stepUpdates.clear();
      _genCancel = token;
    });
    final generator =
        widget.generator ?? LlmDrillGenerator(client: widget.client, prompts: _prompts);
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
        previousSentences: [...group.latest.sentences],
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
    // A completed lesson always starts from task 1 next time.
    await _store?.clearResume();
    if (mounted) _activeResumeState = null;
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

    final store = _store;
    if (resource.source == DrillResourceSource.generated && store != null) {
      await store.markCompleted(resource);
      final list = await store.loadGenerated();
      if (mounted) setState(() => _generatedAll = list);
    }
    var courseUnlocked = false;
    if (resource.courseId.isNotEmpty && store != null) {
      final courses = await store.loadCourses();
      final idx = courses.indexWhere((c) => c.id == resource.courseId);
      if (idx >= 0) {
        final updated = courses[idx].withCompleted(resource.round);
        await store.saveCourse(updated);
        courses[idx] = updated;
        if (mounted) setState(() => _courses = courses);
        courseUnlocked = true;
      }
    }
    if (courseUnlocked && mounted) {
      showAppToast(
        context,
        'Lesson ${resource.round} complete — next lesson unlocked',
        icon: Icons.check_circle_outline_rounded,
      );
    } else if (added > 0 && mounted) {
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
                onLearnDeeper: session.resource.courseId.isNotEmpty
                    ? null
                    : () {
                        final resource = session.resource;
                        final group =
                            _topicGroupFor(
                              resource.topic,
                              resource.level,
                              resource.mode,
                            ) ??
                            (_GeneratedTopic(
                                resource.topic,
                                resource.level,
                                resource.mode,
                              )
                              ..rounds.add(resource));
                        _generateNextRound(group);
                      },
                learnDeeperBusy: _generating,
                onNextLesson: session.resource.courseId.isEmpty
                    ? null
                    : () {
                        final next = _nextCourseLesson(session.resource);
                        if (next != null) _startResource(next);
                      },
                nextLessonLabel: _nextCourseLesson(session.resource) == null
                    ? null
                    : 'Lesson ${_nextCourseLesson(session.resource)!.round} · '
                          '${_nextCourseLesson(session.resource)!.topic}',
                srsStore: _srs,
                resumeKey: _activeResumeKey,
                sessionSeed: _activeSeed,
                enabledKindIds: _activeEnabledKindIds,
                initialResume: _activeResumeState,
                onProgress: _onPlayerProgress,
              )
            : _buildStartScreen(context, cs),
      ),
    );
  }

  Widget _buildStartScreen(BuildContext context, ColorScheme cs) {
    final lessons = _vocabularyTopics;
    final grammar = _grammarTopics;
    final courses = _coursesForPair;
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
                IconButton(
                  key: const ValueKey('custom-drill-share-button'),
                  tooltip: 'Import / export lessons',
                  icon: const Icon(Icons.import_export_rounded, size: 20),
                  onPressed: _openShareDialog,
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
                      _sectionTitle(cs, 'Lessons (${lessons.length})'),
                      if (lessons.isEmpty)
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(AppRadii.card),
                            border: Border.all(color: cs.outlineVariant),
                          ),
                          child: Text(
                            'No lessons yet. Tap “Create a lesson” to make one '
                            'from any topic, or import a shared file.',
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final topic in lessons) ...[
                          _ResourceCard(
                            key: ValueKey(
                              topic.latest.source == DrillResourceSource.premade
                                  ? 'custom-drill-premade-${topic.topic}'
                                  : 'custom-drill-generated-${topic.topic}-${topic.level.id}',
                            ),
                            resource: topic.latest,
                            subtitleOverride: topic.cardSubtitle,
                            onTap: () => _openGeneratedTopic(topic),
                            onDelete: () => _deleteGenerated(topic.latest),
                          ),
                          const SizedBox(height: 10),
                        ],
                      const SizedBox(height: 22),
                      _sectionTitle(cs, 'Grammar (${grammar.length})'),
                      if (grammar.isEmpty)
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(AppRadii.card),
                            border: Border.all(color: cs.outlineVariant),
                          ),
                          child: Text(
                            'No grammar lessons yet. Choose “Grammar” in the '
                            'create dialog to study any grammar point.',
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final topic in grammar) ...[
                          _ResourceCard(
                            key: ValueKey(
                              'custom-drill-grammar-${topic.topic}',
                            ),
                            resource: topic.latest,
                            subtitleOverride: topic.cardSubtitle,
                            onTap: () => _openGeneratedTopic(topic),
                            onDelete: () => _deleteGenerated(topic.latest),
                          ),
                          const SizedBox(height: 10),
                        ],
                      const SizedBox(height: 22),
                      _sectionTitle(cs, 'Courses (${courses.length})'),
                      if (courses.isEmpty)
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(AppRadii.card),
                            border: Border.all(color: cs.outlineVariant),
                          ),
                          child: Text(
                            'No courses yet. Choose “Course” in the create '
                            'dialog to build a multi-lesson path.',
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final course in courses) ...[
                          _CourseCard(
                            key: ValueKey(
                              'custom-drill-course-${course.topic}-${course.level.id}',
                            ),
                            course: course,
                            onTap: () => _openCourse(course),
                            onDelete: () => _deleteCourse(course),
                          ),
                          const SizedBox(height: 10),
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

enum _CreateMode { vocabulary, grammar, course }

class _CreateLessonSheet extends StatelessWidget {
  const _CreateLessonSheet({
    required this.topicController,
    required this.level,
    required this.mode,
    required this.generating,
    required this.steps,
    required this.error,
    required this.lastOutcome,
    required this.onLevelChanged,
    required this.onModeChanged,
    required this.onGenerate,
    required this.onCancel,
    required this.onPlayPartial,
    required this.onClose,
  });

  final TextEditingController topicController;
  final DrillLevel level;
  final _CreateMode mode;
  final bool generating;
  final List<DrillStepUpdate> steps;
  final String? error;
  final DrillGenerationOutcome? lastOutcome;
  final ValueChanged<DrillLevel> onLevelChanged;
  final ValueChanged<_CreateMode> onModeChanged;
  final ValueChanged<String> onGenerate;
  final VoidCallback onCancel;
  final VoidCallback onPlayPartial;
  final VoidCallback onClose;

  bool get _grammar => mode == _CreateMode.grammar;
  bool get _course => mode == _CreateMode.course;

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
                    _grammar
                        ? 'Create a grammar lesson'
                        : (_course ? 'Create a course' : 'Create a lesson'),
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
              _grammar
                  ? 'Type any grammar point — modal verbs, the potential form, '
                        'beginner grammar. The local AI explains it with '
                        'examples, then builds focused grammar practice.'
                  : (_course
                        ? 'Pick a course topic and level. The local AI plans '
                              'subtopics, then builds sequential lessons that '
                              'reuse words from the previous lesson.'
                        : 'Pick a topic and level. The local AI builds words, '
                              'sentences, a dialogue, a short story and verb '
                              'forms — each step checked separately.'),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Center(
              child: SegmentedButton<_CreateMode>(
                key: const ValueKey('custom-drill-create-mode'),
                segments: const [
                  ButtonSegment<_CreateMode>(
                    value: _CreateMode.vocabulary,
                    label: Text('Vocabulary'),
                    icon: Icon(Icons.extension_outlined, size: 16),
                  ),
                  ButtonSegment<_CreateMode>(
                    value: _CreateMode.grammar,
                    label: Text('Grammar'),
                    icon: Icon(Icons.rule_outlined, size: 16),
                  ),
                  ButtonSegment<_CreateMode>(
                    value: _CreateMode.course,
                    label: Text('Course'),
                    icon: Icon(Icons.folder_outlined, size: 16),
                  ),
                ],
                selected: {mode},
                onSelectionChanged: generating
                    ? null
                    : (values) => onModeChanged(values.first),
              ),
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
                labelText: _grammar ? 'Grammar topic' : 'Topic',
                hintText: _grammar
                    ? 'modal verbs, potential form, beginner grammar…'
                    : (_course
                          ? 'everyday conversation, travel, cooking…'
                          : 'sport, cooking, anime…'),
                prefixIcon: Icon(
                  _grammar ? Icons.rule_outlined : Icons.topic_rounded,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
            ),
            if (!_grammar) ...[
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
            ],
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
                      _grammar
                          ? 'Building your grammar lesson…'
                          : (_course
                                ? 'Building your course…'
                                : 'Generating your lesson…'),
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
                  label: Text(
                    _course ? 'Create course' : 'Generate drills',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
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
      DrillGenStepState.skipped => Icon(
        Icons.info_rounded,
        size: 18,
        color: cs.onSurfaceVariant,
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
    final isGrammar = resource.mode == DrillMode.grammar;
    final subtitle =
        subtitleOverride ??
        (isGrammar
            ? 'Grammar · $sentenceCount practice sentences'
            : '${resource.words.length} words · '
                '${sentenceCount == 0 ? 'words only' : '$sentenceCount sentences'} · '
                '${resource.level.label}');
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
                  isGrammar
                      ? Icons.rule_outlined
                      : (premade
                            ? Icons.menu_book_rounded
                            : Icons.auto_awesome_rounded),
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
                    'custom-drill-delete-${resource.mode.id}-${resource.topic}-${resource.level.id}',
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

class _CourseCard extends StatelessWidget {
  const _CourseCard({
    super.key,
    required this.course,
    required this.onTap,
    required this.onDelete,
  });

  final DrillCourse course;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final progress = course.lessonCount == 0
        ? 0.0
        : course.completedCount / course.lessonCount;
    return Material(
      color: cs.surface,
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.card),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: cs.tertiaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.folder_rounded,
                      color: cs.onTertiaryContainer,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          course.topic,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: cs.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${course.completedCount} / ${course.lessonCount} '
                          'lessons completed · ${course.level.label}',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Delete course',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    onPressed: onDelete,
                  ),
                  Icon(Icons.chevron_right_rounded, color: cs.primary),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: cs.surfaceContainerHighest,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CourseLessonsDialog extends StatelessWidget {
  const _CourseLessonsDialog({
    required this.course,
    required this.lessons,
    required this.onClose,
    required this.onPlay,
  });

  final DrillCourse course;
  final List<DrillResource> lessons;
  final VoidCallback onClose;
  final void Function(DrillResource lesson) onPlay;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final progress = course.lessonCount == 0
        ? 0.0
        : course.completedCount / course.lessonCount;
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
                    course.topic,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  key: const ValueKey('course-dialog-close'),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                ),
              ],
            ),
            Text(
              '${course.completedCount} / ${course.lessonCount} lessons '
              'completed · ${course.level.label}',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: cs.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: course.lessonTopics.length,
                  itemBuilder: (context, i) {
                    final number = i + 1;
                    final unlocked = course.isUnlocked(number);
                    final completed = course.isCompleted(number);
                    final lesson = i < lessons.length ? lessons[i] : null;
                    return ListTile(
                      key: ValueKey('course-lesson-${course.id}-$number'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        completed
                            ? Icons.check_circle_rounded
                            : unlocked
                            ? Icons.play_circle_outline_rounded
                            : Icons.lock_outline_rounded,
                        color: completed
                            ? cs.primary
                            : unlocked
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                      title: Text(
                        '$number. ${course.lessonTopics[i]}',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: unlocked ? cs.onSurface : cs.onSurfaceVariant,
                        ),
                      ),
                      subtitle: Text(
                        completed
                            ? 'Completed · practice again'
                            : unlocked
                            ? (lesson == null
                                  ? 'Ready to start'
                                  : '${lesson.words.length} words · '
                                        '${lesson.sentences.length} sentences')
                            : 'Complete lesson $i to unlock',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onTap: unlocked && lesson != null
                          ? () => onPlay(lesson)
                          : null,
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareDialog extends StatelessWidget {
  const _ShareDialog({
    required this.lessons,
    required this.courses,
    required this.onExportLesson,
    required this.onExportCourse,
    required this.onImport,
    required this.onClose,
  });

  final List<DrillResource> lessons;
  final List<DrillCourse> courses;
  final void Function(DrillResource lesson) onExportLesson;
  final void Function(DrillCourse course) onExportCourse;
  final VoidCallback onImport;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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
                    'Share lessons & courses',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  key: const ValueKey('custom-drill-share-close'),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                ),
              ],
            ),
            Text(
              'Export one lesson or one course as a JSON file to share, or '
              'import a file someone sent you.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: OutlinedButton.icon(
                key: const ValueKey('custom-drill-import'),
                onPressed: onImport,
                icon: const Icon(Icons.file_open_outlined, size: 18),
                label: const Text('Import from file'),
              ),
            ),
            const SizedBox(height: 14),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'EXPORT A LESSON',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (lessons.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          'No lessons yet.',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < lessons.length; i++)
                        ListTile(
                          key: ValueKey('share-export-lesson-$i'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.ios_share_rounded,
                            size: 18,
                            color: cs.primary,
                          ),
                          title: Text(
                            lessons[i].round > 1
                                ? '${lessons[i].topic} · Drill ${lessons[i].round}'
                                : lessons[i].topic,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${lessons[i].words.length} words · '
                            '${lessons[i].sentences.length} sentences · '
                            '${lessons[i].level.label}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onTap: () => onExportLesson(lessons[i]),
                        ),
                    const SizedBox(height: 10),
                    Text(
                      'EXPORT A COURSE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (courses.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          'No courses yet.',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (var i = 0; i < courses.length; i++)
                        ListTile(
                          key: ValueKey('share-export-course-$i'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.folder_rounded,
                            size: 18,
                            color: cs.primary,
                          ),
                          title: Text(
                            courses[i].topic,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${courses[i].completedCount} / '
                            '${courses[i].lessonCount} lessons completed · '
                            '${courses[i].level.label} · includes all lessons',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onTap: () => onExportCourse(courses[i]),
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

class _GeneratedTopic {
  _GeneratedTopic(this.topic, this.level, this.mode);
  final String topic;
  final DrillLevel level;
  final DrillMode mode;
  final List<DrillResource> rounds = [];

  DrillResource get latest => rounds.last;

  bool get showSelector => rounds.length > 1 || rounds.any((r) => r.completed);

  String get cardSubtitle {
    final r = latest;
    final s = r.sentences.length;
    final base = r.mode == DrillMode.grammar
        ? 'Grammar · $s practice sentences'
        : '${r.words.length} words · '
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
              group.mode == DrillMode.grammar
                  ? 'Pick a grammar lesson to practise again, or make a new round.'
                  : 'Pick a drill to practise again, or deepen this topic.',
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
