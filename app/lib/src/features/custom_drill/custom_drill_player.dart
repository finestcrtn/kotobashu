// Duolingo-style drill player: new-words intro, progress bar, mixed exercise
// cards, lookup popup, TTS buttons, animated green/red feedback + sounds,
// and a celebratory finish screen.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../chat/app_toast.dart';
import '../chat/lookable_text.dart';
import '../chat/sentence_split.dart';
import '../lookup/dictionary_data.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/popup_placement.dart';
import '../lookup/word_lookup_popup.dart';
import '../lookup/word_resolver.dart';
import '../srs/srs_store.dart';
import 'custom_drill_engine.dart';
import 'custom_drill_resource.dart';
import 'custom_drill_resume.dart';

typedef DrillSpeak = Future<void> Function(String text, String lang);

/// Lookup handlers passed down to the exercise views so target text can use
/// the same tap → lookup popup as the rest of the app.
class DrillLookupHost {
  const DrillLookupHost({
    required this.resolver,
    required this.onLookup,
    required this.onMissedTap,
    required this.onLookupPending,
  });

  final WordResolver resolver;
  final void Function(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )
  onLookup;
  final VoidCallback onMissedTap;
  final void Function(
    String word,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )
  onLookupPending;
}

class CustomDrillPlayer extends StatefulWidget {
  const CustomDrillPlayer({
    super.key,
    required this.session,
    required this.onExit,
    this.random,
    this.lookupResolver,
    this.speak,
    this.onFeedbackSound,
    this.onMissedWord,
    this.onCompleted,
    this.onLearnDeeper,
    this.learnDeeperBusy = false,
    this.onNextLesson,
    this.nextLessonLabel,
    this.srsStore,
    this.resumeKey = '',
    this.sessionSeed = 0,
    this.enabledKindIds = const [],
    this.initialResume,
    this.onProgress,
  });

  final DrillSession session;
  final VoidCallback onExit;

  /// Test seam for match-pair tile order.
  final Random? random;

  /// Active-pair lookup resolver (shared with the main app).
  final WordResolver? lookupResolver;

  /// TTS callback: (text, languageCode). Null in tests that do not care.
  final DrillSpeak? speak;

  /// Plays the correct / wrong chime.
  final void Function(bool correct)? onFeedbackSound;

  /// Called with a word when a word-focused exercise is answered wrong (used
  /// by "Learn from cards" to resurface missed words next time).
  final void Function(String word)? onMissedWord;

  /// Called once when the whole lesson (including any mistakes retry) is
  /// complete — used to add the lesson's words to the card deck.
  final VoidCallback? onCompleted;

  /// Shown as a primary "Learn deeper" action on the finish screen.
  final VoidCallback? onLearnDeeper;
  final bool learnDeeperBusy;

  /// Course lesson continuation: goes straight to the next lesson in the
  /// course instead of showing "Learn deeper".
  final VoidCallback? onNextLesson;
  final String? nextLessonLabel;

  /// Shared deck store for the lookup popup's Add to deck button.
  final SrsStore? srsStore;

  /// Resume snapshot support: only the latest unfinished run is remembered.
  final String resumeKey;
  final int sessionSeed;
  final List<String> enabledKindIds;
  final DrillResumeState? initialResume;
  final void Function(DrillResumeState state)? onProgress;

  @override
  State<CustomDrillPlayer> createState() => _CustomDrillPlayerState();
}

class _CustomDrillPlayerState extends State<CustomDrillPlayer> {
  late List<DrillExercise> _queue;
  late int _originalCount;
  int _index = 0;
  bool? _correct;
  String? _correction;
  String? _feedbackSpeakText;
  String? _feedbackSpeakLang;
  int _correctCount = 0;
  bool _finished = false;
  bool _showIntro = false;
  bool get _hasIntro =>
      widget.session.introWords.isNotEmpty ||
      widget.session.grammarIntro != null;
  bool _retryPhase = false;
  final List<DrillExercise> _failedOriginals = [];
  int _retryFixed = 0;
  bool _completedNotified = false;

  final GlobalKey _popupKey = GlobalKey();
  OverlayEntry? _lookupOverlay;
  LookupResult? _lookupActive;
  Rect? _lookupAnchor;

  List<DrillExercise> get _exercises => widget.session.exercises;

  @override
  void initState() {
    super.initState();
    _queue = [...widget.session.exercises];
    _originalCount = _queue.length;
    _showIntro = _hasIntro;
    final saved = widget.initialResume;
    if (saved != null &&
        saved.resourceKey.isNotEmpty &&
        saved.resourceKey == widget.resumeKey) {
      final failed = <DrillExercise>[];
      for (final idx in saved.failedOriginalIndices) {
        if (idx >= 0 && idx < _exercises.length) failed.add(_exercises[idx]);
      }
      _failedOriginals.addAll(failed);
      _correctCount = saved.correctCount;
      _retryFixed = saved.retryFixed;
      _retryPhase = saved.retryPhase && failed.isNotEmpty;
      _queue = _retryPhase
          ? [..._exercises, ..._failedOriginals]
          : [..._exercises];
      _originalCount = _exercises.length;
      _index = saved.index.clamp(0, _queue.length - 1);
      _showIntro = _index == 0 && _hasIntro;
    }
  }

  DrillResumeState _currentResume() => DrillResumeState(
    resourceKey: widget.resumeKey,
    seed: widget.sessionSeed,
    enabledKinds: widget.enabledKindIds,
    index: _index,
    retryPhase: _retryPhase,
    failedOriginalIndices: [
      for (final e in _failedOriginals) _exercises.indexOf(e),
    ]..removeWhere((i) => i < 0),
    correctCount: _correctCount,
    retryFixed: _retryFixed,
  );

  void _notifyProgress() => widget.onProgress?.call(_currentResume());

  @override
  void dispose() {
    _lookupOverlay?.remove();
    _lookupOverlay = null;
    super.dispose();
  }

  void _onChecked(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  }) {
    if (!mounted || _correct != null) return;
    final isRetry = _index >= _originalCount;
    setState(() {
      _correct = correct;
      _correction = correction;
      _feedbackSpeakText = speakText;
      _feedbackSpeakLang = speakLang;
      if (correct) {
        if (isRetry) {
          _retryFixed++;
        } else {
          _correctCount++;
        }
      } else if (!isRetry) {
        _failedOriginals.add(_queue[_index]);
      }
    });
    _notifyProgress();
    widget.onFeedbackSound?.call(correct);
    if (!correct) {
      final focus = _queue[_index].focusWord;
      if (focus != null && focus.trim().isNotEmpty) {
        widget.onMissedWord?.call(focus);
      }
    }
  }

  void _playWrongSound() {
    widget.onFeedbackSound?.call(false);
  }

  void _continue() {
    _dismissLookup();
    final nextIndex = _index + 1;
    if (nextIndex < _queue.length) {
      setState(() {
        _index = nextIndex;
        _correct = null;
        _correction = null;
        _feedbackSpeakText = null;
        _feedbackSpeakLang = null;
      });
      _notifyProgress();
      return;
    }
    if (!_retryPhase && _failedOriginals.isNotEmpty) {
      setState(() {
        _retryPhase = true;
        _queue = [..._exercises, ..._failedOriginals];
        _index = _originalCount;
        _correct = null;
        _correction = null;
        _feedbackSpeakText = null;
        _feedbackSpeakLang = null;
      });
      _notifyProgress();
      return;
    }
    setState(() {
      _finished = true;
      _feedbackSpeakText = null;
      _feedbackSpeakLang = null;
    });
    if (!_completedNotified) {
      _completedNotified = true;
      widget.onCompleted?.call();
    }
  }

  void _skip() {
    if (_correct != null) return;
    _dismissLookup();
    if (_index + 1 < _queue.length) {
      setState(() {
        _index++;
        _feedbackSpeakText = null;
        _feedbackSpeakLang = null;
      });
      _notifyProgress();
      return;
    }
    _continue();
  }

  void _restart() {
    _dismissLookup();
    setState(() {
      _queue = [..._exercises];
      _originalCount = _queue.length;
      _index = 0;
      _correct = null;
      _correction = null;
      _feedbackSpeakText = null;
      _feedbackSpeakLang = null;
      _correctCount = 0;
      _finished = false;
      _showIntro = false;
      _retryPhase = false;
      _failedOriginals.clear();
      _retryFixed = 0;
      _completedNotified = false;
    });
    _notifyProgress();
  }

  // ------------------------------------------------------------- lookup

  void _dismissLookup() {
    _lookupOverlay?.remove();
    _lookupOverlay = null;
    _lookupActive = null;
    _lookupAnchor = null;
  }

  void _handleLookupPending(
    String word,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  ) {
    _handleLookup(
      LookupResult.loading(word, 0, word.length),
      anchorGlobal,
      tapGlobal,
      bubbleText,
    );
  }

  void _handleLookup(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  ) {
    final popupBox = _popupKey.currentContext?.findRenderObject() as RenderBox?;
    final finished =
        _lookupActive?.presentation == LookupCardPresentation.definition;
    if (popupBox != null && popupBox.attached && finished) {
      if (popupBox.paintBounds.contains(popupBox.globalToLocal(tapGlobal))) {
        return;
      }
    }
    _lookupActive = result;
    _lookupAnchor = anchorGlobal;
    _refreshLookupOverlay(bubbleText);
  }

  void _refreshLookupOverlay([String? bubbleText]) {
    _lookupOverlay?.remove();
    _lookupOverlay = null;
    final result = _lookupActive;
    final anchor = _lookupAnchor;
    if (result == null || anchor == null || !mounted) return;
    final media = MediaQuery.of(context);
    const natural = Size(kWordLookupPopupWidth, kWordLookupPopupHeight);
    final scale = PopupPlacement.fitScale(
      screen: media.size,
      padding: media.padding,
      naturalSize: natural,
      scale: kWordLookupPopupScale,
    );
    final pos = PopupPlacement.place(
      anchor: anchor,
      screen: media.size,
      padding: media.padding,
      naturalSize: natural,
      scale: scale,
    );
    final isDefinition =
        result.presentation == LookupCardPresentation.definition &&
        result.entries.isNotEmpty;
    final srs = widget.srsStore;
    final alreadyInDeck =
        isDefinition &&
        srs != null &&
        srs.findByExpression(result.primary.expression) != null;
    final targetLang = widget.session.resource.targetLang;
    _lookupOverlay = OverlayEntry(
      builder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismissLookup,
              child: Container(color: Colors.transparent),
            ),
          ),
          Positioned(
            left: pos.dx,
            top: pos.dy,
            child: GestureDetector(
              onTap: () {},
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topLeft,
                child: WordLookupPopup(
                  key: _popupKey,
                  result: result,
                  onClose: _dismissLookup,
                  alreadyInDeck: alreadyInDeck,
                  onAddToDeck: !isDefinition || alreadyInDeck || srs == null
                      ? null
                      : () => _addLookupWordToDeck(
                          srs,
                          result,
                          bubbleText ?? result.source,
                          targetLang,
                        ),
                  onSpeak: isDefinition && widget.speak != null
                      ? () => unawaited(
                          widget.speak!(result.primary.expression, targetLang),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_lookupOverlay!);
  }

  void _addLookupWordToDeck(
    SrsStore srs,
    LookupResult result,
    String contextText,
    String targetLang,
  ) {
    final primary = result.primary;
    if (srs.findByExpression(primary.expression) != null) return;
    final groups = parseJitendexGroups(primary.glossary);
    String glosses;
    if (groups.isNotEmpty) {
      final first = groups.first;
      final gl = first.senses.isNotEmpty
          ? first.senses.first.glosses.join(', ')
          : '';
      glosses = gl.isNotEmpty ? gl : primary.glossTexts.join(' | ');
      if (first.senses.length > 1) {
        glosses +=
            ' | ${first.senses.skip(1).map((s) => s.glosses.join(', ')).join(' | ')}';
      }
    } else {
      glosses = primary.glossTexts.join(' | ');
    }
    final sentences = SentenceSplitter.split(contextText);
    var offset = 0;
    var sentence = contextText;
    for (final s in sentences) {
      final end = offset + s.length;
      if (result.start >= offset && result.start < end) {
        sentence = s;
        break;
      }
      offset = end;
    }
    srs.insertCard(
      expression: primary.expression,
      reading: primary.reading,
      glossesJson: glosses,
      contextSentence: sentence,
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: targetLang,
    );
    showAppToast(context, 'Added ${primary.expression} to deck');
    _refreshLookupOverlay(contextText);
  }

  DrillLookupHost? _lookupHost() {
    final resolver = widget.lookupResolver;
    if (resolver == null) return null;
    return DrillLookupHost(
      resolver: resolver,
      onLookup: _handleLookup,
      onMissedTap: _dismissLookup,
      onLookupPending: _handleLookupPending,
    );
  }

  // ------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_exercises.isEmpty) {
      return SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'No drills available for this resource yet.',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                key: const ValueKey('custom-drill-exit-empty'),
                onPressed: widget.onExit,
                child: const Text('Back to lessons'),
              ),
            ],
          ),
        ),
      );
    }
    if (_showIntro && _hasIntro) {
      final lookup = _lookupHost();
      final intro = widget.session.grammarIntro;
      return intro != null
          ? _buildGrammarIntro(context, cs, intro, lookup)
          : _buildIntro(context, cs);
    }
    if (_finished) return _buildFinished(context, cs);
    final exercise = _queue[_index];
    final isRetry = _index >= _originalCount;
    final retryTotal = _queue.length - _originalCount;
    final fraction = isRetry
        ? (_index - _originalCount + (_correct != null ? 1 : 0)) /
              max(1, retryTotal)
        : (_index + (_correct != null ? 1 : 0)) / max(1, _originalCount);
    final progressLabel = isRetry
        ? 'Mistakes ${_index - _originalCount + 1} / $retryTotal'
        : '${_index + 1} / $_originalCount';
    final lookup = _lookupHost();
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('custom-drill-close'),
                  tooltip: 'Quit lesson',
                  icon: const Icon(Icons.close_rounded, size: 26),
                  onPressed: widget.onExit,
                ),
                const SizedBox(width: 4),
                Expanded(child: _AnimatedProgressBar(fraction: fraction)),
                const SizedBox(width: 12),
                Text(
                  progressLabel,
                  key: const ValueKey('custom-drill-progress-label'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: AnimatedSwitcher(
                    duration: AppMotion.durationFor(
                      context,
                      AppMotion.transition,
                    ),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0.06, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: KeyedSubtree(
                      key: ValueKey('drill-$_index-${exercise.kind.name}'),
                      child: _buildExercise(context, exercise, lookup),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_correct == null) _buildSkipButton(context),
          if (_correct != null) _buildFeedback(context, cs, lookup),
        ],
      ),
    );
  }

  Widget _buildSkipButton(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(right: 18, bottom: 4),
        child: InkWell(
          key: const ValueKey('custom-drill-skip'),
          borderRadius: BorderRadius.circular(8),
          onTap: _skip,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              'Skip',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIntro(BuildContext context, ColorScheme cs) {
    final targetLang = widget.session.resource.targetLang;
    final lookup = _lookupHost();
    final words = widget.session.introWords;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('custom-drill-close'),
                  tooltip: 'Quit lesson',
                  icon: const Icon(Icons.close_rounded, size: 26),
                  onPressed: widget.onExit,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'New words',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Get to know these words first',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      for (final word in words) ...[
                        _IntroWordCard(
                          key: ValueKey('intro-word-${word.word}'),
                          word: word,
                          lookup: lookup,
                          speak: widget.speak,
                          targetLang: targetLang,
                        ),
                        const SizedBox(height: 10),
                      ],
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 48,
                        child: FilledButton(
                          key: const ValueKey('custom-drill-intro-continue'),
                          onPressed: () => setState(() => _showIntro = false),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadii.control,
                              ),
                            ),
                          ),
                          child: const Text(
                            'Continue',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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

  /// The structured first page of a grammar lesson: explanation, key
  /// patterns and examples, each in its own card, then "Start practice".
  Widget _buildGrammarIntro(
    BuildContext context,
    ColorScheme cs,
    DrillGrammarIntro intro,
    DrillLookupHost? lookup,
  ) {
    final resource = widget.session.resource;
    final targetLang = resource.targetLang;
    final speak = widget.speak;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('custom-drill-close'),
                  tooltip: 'Quit lesson',
                  icon: const Icon(Icons.close_rounded, size: 26),
                  onPressed: widget.onExit,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'Grammar',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        resource.topic,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (intro.overview.isNotEmpty) ...[
                        _PromptCard(
                          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                          child: _drillText(
                            intro.overview,
                            lookup: lookup,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.45,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                      if (intro.rules.isNotEmpty) ...[
                        _grammarSectionLabel(cs, 'Key patterns', Icons.rule_outlined),
                        const SizedBox(height: 8),
                        _PromptCard(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < intro.rules.length; i++) ...[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(top: 7),
                                      child: Container(
                                        width: 7,
                                        height: 7,
                                        decoration: BoxDecoration(
                                          color: cs.primary,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _drillText(
                                        intro.rules[i],
                                        lookup: lookup,
                                        style: TextStyle(
                                          fontSize: 14,
                                          height: 1.4,
                                          color: cs.onSurface,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (i != intro.rules.length - 1)
                                  const SizedBox(height: 12),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                      if (intro.examples.isNotEmpty) ...[
                        _grammarSectionLabel(cs, 'Examples', Icons.menu_book_outlined),
                        const SizedBox(height: 8),
                        for (final example in intro.examples) ...[
                          _PromptCard(
                            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _drillText(
                                        example.target,
                                        lookup: lookup,
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                          height: 1.35,
                                          color: cs.onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        example.native,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                _speakButton(
                                  speak: speak,
                                  text: example.target,
                                  lang: targetLang,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 48,
                        child: FilledButton(
                          key: const ValueKey('custom-drill-intro-continue'),
                          onPressed: () => setState(() => _showIntro = false),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadii.control,
                              ),
                            ),
                          ),
                          child: const Text(
                            'Start practice',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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

  Widget _grammarSectionLabel(ColorScheme cs, String label, IconData icon) =>
      Row(
        children: [
          Icon(icon, size: 16, color: cs.primary),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: cs.primary,
            ),
          ),
        ],
      );

  Widget _buildExercise(
    BuildContext context,
    DrillExercise exercise,
    DrillLookupHost? lookup,
  ) {
    final targetLang = widget.session.resource.targetLang;
    final nativeLang = widget.session.resource.nativeLang;
    final speak = widget.speak;
    return switch (exercise) {
      MatchPairsExercise e => _MatchPairsView(
        key: ValueKey('match-${e.hashCode}-$_index'),
        exercise: e,
        targetLang: targetLang,
        speak: speak,
        onChecked: _onChecked,
        onWrongPair: _playWrongSound,
        random: widget.random ?? Random(widget.sessionSeed + _index * 997),
      ),
      WordOrderExercise e => _WordOrderView(
        key: ValueKey('order-${e.hashCode}-$_index'),
        exercise: e,
        speak: speak,
        nativeLang: nativeLang,
        onChecked: _onChecked,
      ),
      MultipleChoiceExercise e => _MultipleChoiceView(
        key: ValueKey('mc-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        targetLang: targetLang,
        onChecked: _onChecked,
      ),
      MeaningChoiceExercise e => _MeaningChoiceView(
        key: ValueKey('meaning-${e.hashCode}-$_index'),
        exercise: e,
        speak: speak,
        targetLang: targetLang,
        onChecked: _onChecked,
      ),
      TypedClozeExercise e => _TypedClozeView(
        key: ValueKey('typed-cloze-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        onChecked: _onChecked,
      ),
      SentenceMatchExercise e => _SentenceMatchView(
        key: ValueKey('sentence-match-${e.hashCode}-$_index'),
        exercise: e,
        targetLang: targetLang,
        speak: speak,
        onChecked: _onChecked,
        onWrongPair: _playWrongSound,
        random: widget.random ?? Random(widget.sessionSeed + _index * 997),
      ),
      ClozeExercise e => _ClozeView(
        key: ValueKey('cloze-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        onChecked: _onChecked,
      ),
      ErrorCorrectionExercise e => _ErrorCorrectionView(
        key: ValueKey('error-${e.hashCode}-$_index'),
        exercise: e,
        speak: speak,
        onChecked: _onChecked,
      ),
      TypedTranslationExercise e => _TypedTranslationView(
        key: ValueKey('typed-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        targetLang: targetLang,
        onChecked: _onChecked,
      ),
      TypedSentenceExercise e => _TypedSentenceView(
        key: ValueKey('typed-sentence-${e.hashCode}-$_index'),
        exercise: e,
        speak: speak,
        nativeLang: nativeLang,
        onChecked: _onChecked,
      ),
      DialogueExercise e => _DialogueView(
        key: ValueKey('dialogue-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        onChecked: _onChecked,
      ),
      StoryFillExercise e => _StoryFillView(
        key: ValueKey('story-fill-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        onChecked: _onChecked,
      ),
      StoryComprehensionExercise e => _StoryComprehensionView(
        key: ValueKey('story-mc-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        onChecked: _onChecked,
      ),
      ParticleExercise e => _ParticleView(
        key: ValueKey('particle-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        onChecked: _onChecked,
      ),
      ConjugationExercise e => _ConjugationView(
        key: ValueKey('conjugation-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        onChecked: _onChecked,
      ),
      ListeningExercise e => _ListeningView(
        key: ValueKey('listening-${e.hashCode}-$_index'),
        exercise: e,
        speak: speak,
        onChecked: _onChecked,
      ),
      GrammarChoiceExercise e => _GrammarChoiceView(
        key: ValueKey('grammar-${e.hashCode}-$_index'),
        exercise: e,
        lookup: lookup,
        speak: speak,
        nativeLang: nativeLang,
        onChecked: _onChecked,
      ),
      ListenTapExercise e => _ListenTapView(
        key: ValueKey('listen-tap-${e.hashCode}-$_index'),
        exercise: e,
        speak: speak,
        onChecked: _onChecked,
      ),
    };
  }

  Widget _buildFeedback(
    BuildContext context,
    ColorScheme cs,
    DrillLookupHost? lookup,
  ) {
    final ok = _correct ?? false;
    final accent = ok ? _successColor(context) : cs.error;
    final foreground = _onAccent(accent);
    final isLast = _index + 1 >= _exercises.length;
    final correction = _correction;
    final panel = Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.13),
        border: Border(
          top: BorderSide(color: accent.withValues(alpha: 0.55), width: 1.5),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.55, end: 1),
                      duration: AppMotion.durationFor(
                        context,
                        const Duration(milliseconds: 320),
                      ),
                      curve: Curves.elasticOut,
                      builder: (context, scale, child) =>
                          Transform.scale(scale: scale, child: child),
                      child: Icon(
                        ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
                        color: accent,
                        size: 32,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ok ? 'Correct!' : 'Not quite',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: accent,
                            ),
                          ),
                          if (correction != null &&
                              correction.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: _drillText(
                                correction,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.3,
                                  color: cs.onSurface,
                                ),
                                lookup: lookup,
                                maxLines: 3,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (_feedbackSpeakText != null &&
                        _feedbackSpeakLang != null &&
                        widget.speak != null)
                      _speakButton(
                        key: const ValueKey('drill-speak-feedback'),
                        speak: widget.speak,
                        text: _feedbackSpeakText!,
                        lang: _feedbackSpeakLang!,
                        size: 22,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    key: const ValueKey('custom-drill-continue'),
                    onPressed: _continue,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: foreground,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.control),
                      ),
                    ),
                    child: Text(
                      isLast ? 'Finish' : 'Continue',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.durationFor(context, AppMotion.standard),
      curve: AppMotion.enter,
      builder: (context, t, child) => Transform.translate(
        offset: Offset(0, (1 - t) * 28),
        child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
      ),
      child: panel,
    );
  }

  Widget _buildFinished(BuildContext context, ColorScheme cs) {
    final total = _originalCount;
    final perfect = _correctCount == total;
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.4, end: 1),
                  duration: AppMotion.durationFor(
                    context,
                    const Duration(milliseconds: 520),
                  ),
                  curve: Curves.elasticOut,
                  builder: (context, scale, child) =>
                      Transform.scale(scale: scale, child: child),
                  child: Container(
                    width: 120,
                    height: 120,
                    decoration: BoxDecoration(
                      color: _successColor(context).withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      perfect ? Icons.emoji_events_rounded : Icons.star_rounded,
                      size: 72,
                      color: _successColor(context),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Lesson complete!',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '$_correctCount / $total correct',
                  key: const ValueKey('custom-drill-score'),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                if (_failedOriginals.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Mistakes fixed: $_retryFixed / ${_failedOriginals.length}',
                    key: const ValueKey('custom-drill-mistakes-score'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (widget.onNextLesson != null) ...[
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 58,
                    child: FilledButton(
                      key: const ValueKey('custom-drill-next-lesson'),
                      onPressed: widget.onNextLesson,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.arrow_forward_rounded, size: 22),
                          const SizedBox(width: 10),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Next lesson',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (widget.nextLessonLabel != null)
                                Text(
                                  widget.nextLessonLabel!,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                    color: cs.onPrimary.withValues(alpha: 0.82),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (widget.onLearnDeeper != null) ...[
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 58,
                    child: FilledButton(
                      key: const ValueKey('custom-drill-learn-deeper'),
                      onPressed: widget.learnDeeperBusy
                          ? null
                          : widget.onLearnDeeper,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      child: widget.learnDeeperBusy
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: cs.onPrimary,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                const Text('Creating new tasks…'),
                              ],
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.add_circle_outline_rounded,
                                  size: 22,
                                ),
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
                                        color: cs.onPrimary.withValues(
                                          alpha: 0.82,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    key: const ValueKey('custom-drill-again'),
                    onPressed: _restart,
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.control),
                      ),
                    ),
                    child: const Text(
                      'Practice again',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton(
                    key: const ValueKey('custom-drill-back'),
                    onPressed: widget.onExit,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.control),
                      ),
                    ),
                    child: const Text(
                      'Back to lessons',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --------------------------------------------------------------- helpers

Color _successColor(BuildContext context) {
  final semantic =
      Theme.of(context).extension<AppSemanticColors>() ??
      AppSemanticColors.light;
  return semantic.suggest;
}

Color _onAccent(Color color) =>
    ThemeData.estimateBrightnessForColor(color) == Brightness.dark
    ? Colors.white
    : Colors.black87;

Color _mistakeSoft(BuildContext context, ColorScheme cs) =>
    cs.error.withValues(alpha: 0.12);

Widget _drillText(
  String text, {
  TextStyle? style,
  TextAlign? textAlign,
  DrillLookupHost? lookup,
  int? maxLines,
  Key? key,
}) {
  if (lookup == null) {
    return Text(
      text,
      key: key,
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
  return LookableText(
    key: key,
    text: text,
    style: style,
    textAlign: textAlign,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    lookupEngine: lookup.resolver,
    onLookup: lookup.onLookup,
    onMissedTap: lookup.onMissedTap,
    onLookupPending: lookup.onLookupPending,
  );
}

Widget _speakButton({
  Key? key,
  required DrillSpeak? speak,
  required String text,
  required String lang,
  double size = 22,
  String? tooltip,
}) {
  if (speak == null || text.trim().isEmpty) return const SizedBox.shrink();
  return IconButton(
    key: key,
    tooltip: tooltip ?? 'Play audio',
    icon: Icon(Icons.volume_up_rounded, size: size),
    visualDensity: VisualDensity.compact,
    onPressed: () => unawaited(speak(text, lang)),
  );
}

class _AnimatedProgressBar extends StatefulWidget {
  const _AnimatedProgressBar({required this.fraction});
  final double fraction;
  @override
  State<_AnimatedProgressBar> createState() => _AnimatedProgressBarState();
}

class _AnimatedProgressBarState extends State<_AnimatedProgressBar> {
  double _from = 0;

  @override
  void didUpdateWidget(covariant _AnimatedProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _from = oldWidget.fraction;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 12,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: cs.surfaceContainerHighest),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: _from, end: widget.fraction),
              duration: AppMotion.durationFor(context, AppMotion.transition),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value.clamp(0.0, 1.0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _successColor(context),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PromptTitle extends StatelessWidget {
  const _PromptTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: cs.onSurfaceVariant,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _PromptCard extends StatelessWidget {
  const _PromptCard({required this.child, this.padding});
  final Widget child;
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadii.feature),
        border: Border.all(color: cs.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _WordChip extends StatelessWidget {
  const _WordChip({
    super.key,
    required this.text,
    this.onTap,
    this.backgroundColor,
    this.borderColor,
  });

  final String text;
  final VoidCallback? onTap;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: backgroundColor ?? cs.surface,
      borderRadius: BorderRadius.circular(AppRadii.control),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.control),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.control),
            border: Border.all(
              color: borderColor ?? cs.outlineVariant,
              width: 1.5,
            ),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _IntroWordCard extends StatelessWidget {
  const _IntroWordCard({
    super.key,
    required this.word,
    required this.lookup,
    required this.speak,
    required this.targetLang,
  });
  final DrillWord word;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final String targetLang;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _drillText(
                  word.word,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: cs.onSurface,
                  ),
                  lookup: lookup,
                ),
                const SizedBox(height: 2),
                Text(
                  word.reading.isNotEmpty && word.reading != word.word
                      ? '${word.reading} · ${word.meaning}'
                      : word.meaning,
                  style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          _speakButton(
            key: ValueKey('intro-speak-${word.word}'),
            speak: speak,
            text: word.word,
            lang: targetLang,
            tooltip: 'Hear ${word.word}',
          ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------- Word order

class _WordOrderView extends StatefulWidget {
  const _WordOrderView({
    super.key,
    required this.exercise,
    required this.speak,
    required this.nativeLang,
    required this.onChecked,
  });
  final WordOrderExercise exercise;
  final DrillSpeak? speak;
  final String nativeLang;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_WordOrderView> createState() => _WordOrderViewState();
}

class _WordOrderViewState extends State<_WordOrderView> {
  final List<int> _selected = [];
  bool _checked = false;
  bool _correct = false;

  void _add(int bankIndex) {
    if (_checked || _selected.contains(bankIndex)) return;
    setState(() => _selected.add(bankIndex));
  }

  void _removeAt(int answerIndex) {
    if (_checked || answerIndex < 0 || answerIndex >= _selected.length) return;
    setState(() => _selected.removeAt(answerIndex));
  }

  List<String> get _answerTokens => [
    for (final i in _selected) widget.exercise.bank[i],
  ];

  void _check() {
    if (_checked || _selected.isEmpty) return;
    final chosen = _answerTokens;
    final expected = widget.exercise.tokens;
    var same = chosen.length == expected.length;
    if (same) {
      for (var i = 0; i < expected.length; i++) {
        if (chosen[i] != expected[i]) {
          same = false;
          break;
        }
      }
    }
    setState(() {
      _checked = true;
      _correct = same;
    });
    widget.onChecked(
      same,
      correction: same ? null : widget.exercise.target,
      speakText: widget.exercise.target,
      speakLang: widget.exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    final exercise = widget.exercise;
    final borderColor = !_checked
        ? cs.outlineVariant
        : _correct
        ? success
        : cs.error;
    final answerBg = !_checked
        ? cs.surfaceContainerLow
        : _correct
        ? success.withValues(alpha: 0.12)
        : _mistakeSoft(context, cs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PromptTitle(
          exercise.hasDistractors
              ? 'Build the sentence — extra words are decoys'
              : 'Translate this sentence',
        ),
        _PromptCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  exercise.native,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                    color: cs.onSurface,
                  ),
                ),
              ),
              _speakButton(
                key: const ValueKey('drill-speak-native-prompt'),
                speak: widget.speak,
                text: exercise.native,
                lang: widget.nativeLang,
                size: 22,
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        DragTarget<int>(
          onWillAcceptWithDetails: (details) =>
              !_checked && !_selected.contains(details.data),
          onAcceptWithDetails: (details) => _add(details.data),
          builder: (context, candidateData, rejectedData) {
            final dragging = candidateData.isNotEmpty;
            return AnimatedContainer(
              duration: AppMotion.durationFor(context, AppMotion.quick),
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 74),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: answerBg,
                borderRadius: BorderRadius.circular(AppRadii.card),
                border: Border.all(
                  color: dragging ? cs.primary : borderColor,
                  width: dragging ? 2 : 1.5,
                ),
              ),
              child: _selected.isEmpty
                  ? Center(
                      child: Text(
                        'Tap or drag the words in order',
                        style: TextStyle(
                          fontSize: 14,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    )
                  : Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < _selected.length; i++)
                          _WordChip(
                            key: ValueKey('word-answer-$i'),
                            text: exercise.bank[_selected[i]],
                            onTap: _checked ? null : () => _removeAt(i),
                            backgroundColor: _checked
                                ? (_correct
                                      ? success.withValues(alpha: 0.18)
                                      : cs.error.withValues(alpha: 0.16))
                                : cs.surface,
                            borderColor: _checked
                                ? (_correct ? success : cs.error)
                                : cs.outlineVariant,
                          ),
                      ],
                    ),
            );
          },
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            for (var i = 0; i < exercise.bank.length; i++)
              if (!_selected.contains(i))
                Draggable<int>(
                  data: i,
                  maxSimultaneousDrags: _checked ? 0 : 1,
                  feedback: Material(
                    color: Colors.transparent,
                    child: _WordChip(text: exercise.bank[i]),
                  ),
                  childWhenDragging: Opacity(
                    opacity: 0.25,
                    child: _WordChip(text: exercise.bank[i]),
                  ),
                  child: _WordChip(
                    key: ValueKey('word-bank-$i'),
                    text: exercise.bank[i],
                    onTap: _checked ? null : () => _add(i),
                    backgroundColor: cs.surface,
                  ),
                ),
          ],
        ),
        if (!_checked) ...[
          const SizedBox(height: 26),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const ValueKey('custom-drill-check'),
              onPressed: _selected.isEmpty ? null : _check,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              child: const Text(
                'Check',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------- Multiple choice

class _MultipleChoiceView extends StatefulWidget {
  const _MultipleChoiceView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.targetLang,
    required this.onChecked,
  });
  final MultipleChoiceExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final String targetLang;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_MultipleChoiceView> createState() => _MultipleChoiceViewState();
}

class _MultipleChoiceViewState extends State<_MultipleChoiceView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final correct = index == widget.exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct
          ? null
          : 'Answer: ${widget.exercise.options[widget.exercise.correctIndex]}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PromptTitle(
          exercise.isSentence
              ? 'Choose the correct translation'
              : 'What does this word mean?',
        ),
        _PromptCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Center(
                  child: _drillText(
                    exercise.prompt,
                    textAlign: TextAlign.center,
                    lookup: widget.lookup,
                    style: TextStyle(
                      fontSize: exercise.isSentence ? 23 : 34,
                      fontWeight: FontWeight.w800,
                      height: 1.3,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
              _speakButton(
                key: const ValueKey('drill-speak-prompt'),
                speak: widget.speak,
                text: exercise.prompt,
                lang: widget.targetLang,
                size: 22,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('mc-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

enum _OptionState { idle, selected, correct, wrong, dimmed }

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    super.key,
    required this.text,
    required this.state,
    this.onTap,
  });

  final String text;
  final _OptionState state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    final bg = switch (state) {
      _OptionState.correct => success.withValues(alpha: 0.14),
      _OptionState.wrong => cs.error.withValues(alpha: 0.14),
      _OptionState.selected => cs.primary.withValues(alpha: 0.12),
      _OptionState.dimmed => cs.surfaceContainerLow.withValues(alpha: 0.6),
      _OptionState.idle => cs.surface,
    };
    final border = switch (state) {
      _OptionState.correct => success,
      _OptionState.wrong => cs.error,
      _OptionState.selected => cs.primary,
      _ => cs.outlineVariant,
    };
    final fg = switch (state) {
      _OptionState.correct => success,
      _OptionState.wrong => cs.error,
      _OptionState.selected => cs.primary,
      _OptionState.dimmed => cs.onSurfaceVariant,
      _OptionState.idle => cs.onSurface,
    };
    final IconData? trailingIcon = switch (state) {
      _OptionState.correct => Icons.check_circle_rounded,
      _OptionState.wrong => Icons.cancel_rounded,
      _ => null,
    };
    final trailingColor = state == _OptionState.correct ? success : cs.error;
    return Semantics(
      button: onTap != null,
      child: AnimatedContainer(
        duration: AppMotion.durationFor(context, AppMotion.quick),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadii.control),
          border: Border.all(color: border, width: 1.5),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.control),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppRadii.control),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ),
                  if (trailingIcon != null) ...[
                    Icon(trailingIcon, color: trailingColor),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------- Cloze

class _ClozeView extends StatefulWidget {
  const _ClozeView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.onChecked,
  });
  final ClozeExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_ClozeView> createState() => _ClozeViewState();
}

class _ClozeViewState extends State<_ClozeView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final correct = index == widget.exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${widget.exercise.answer}',
      speakText: widget.exercise.target,
      speakLang: widget.exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    final exercise = widget.exercise;
    final isJa = exercise.targetLang.trim().toLowerCase() == 'ja';
    final chosenText = _selected == null ? null : exercise.options[_selected!];
    final blankColor = _selected == null
        ? cs.outlineVariant
        : _selected == exercise.correctIndex
        ? success
        : cs.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Fill in the blank'),
        _PromptCard(
          child: Column(
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: isJa ? 0 : 5,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < exercise.tokens.length; i++)
                    if (i == exercise.blankIndex)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        constraints: const BoxConstraints(minWidth: 62),
                        decoration: BoxDecoration(
                          color: blankColor.withValues(
                            alpha: _selected == null ? 0.12 : 0.2,
                          ),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: blankColor, width: 1.5),
                        ),
                        child: Text(
                          chosenText ?? '____',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _selected == null
                                ? cs.onSurfaceVariant
                                : (_selected == exercise.correctIndex
                                      ? success
                                      : cs.error),
                          ),
                        ),
                      )
                    else
                      _drillText(
                        exercise.tokens[i],
                        lookup: widget.lookup,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                          color: cs.onSurface,
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                exercise.native,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('cloze-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

// ------------------------------------------------------------ Error correction

class _ErrorCorrectionView extends StatefulWidget {
  const _ErrorCorrectionView({
    super.key,
    required this.exercise,
    required this.speak,
    required this.onChecked,
  });
  final ErrorCorrectionExercise exercise;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_ErrorCorrectionView> createState() => _ErrorCorrectionViewState();
}

class _ErrorCorrectionViewState extends State<_ErrorCorrectionView> {
  int? _selectedToken;
  int? _selectedOption;
  bool _checked = false;

  void _check() {
    if (_checked || _selectedToken == null || _selectedOption == null) return;
    final correct =
        _selectedToken == widget.exercise.wrongIndex &&
        _selectedOption == widget.exercise.correctIndex;
    setState(() {
      _checked = true;
    });
    widget.onChecked(
      correct,
      correction: correct ? null : widget.exercise.target,
      speakText: widget.exercise.target,
      speakLang: widget.exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    final isJa = exercise.targetLang.trim().toLowerCase() == 'ja';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Tap the wrong word, then pick the fix'),
        _PromptCard(
          child: Column(
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: isJa ? 0 : 4,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < exercise.tokens.length; i++)
                    _CorrectionToken(
                      key: ValueKey('error-token-$i'),
                      text: exercise.tokens[i],
                      isPunctuation: isDrillPunctuation(exercise.tokens[i]),
                      selected: _selectedToken == i,
                      checked: _checked,
                      isWrongSpot: i == exercise.wrongIndex,
                      onTap: _checked
                          ? null
                          : () => setState(() => _selectedToken = i),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                exercise.native,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Pick the correct word',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('error-option-$i'),
            text: exercise.options[i],
            state: _optionState(i),
            onTap: _checked ? null : () => setState(() => _selectedOption = i),
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 8),
        ],
        if (!_checked) ...[
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const ValueKey('error-check'),
              onPressed: _selectedToken == null || _selectedOption == null
                  ? null
                  : _check,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              child: const Text(
                'Check',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }

  _OptionState _optionState(int index) {
    if (!_checked) {
      return _selectedOption == index
          ? _OptionState.selected
          : _OptionState.idle;
    }
    if (index == widget.exercise.correctIndex) return _OptionState.correct;
    if (index == _selectedOption) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

class _CorrectionToken extends StatelessWidget {
  const _CorrectionToken({
    super.key,
    required this.text,
    required this.isPunctuation,
    required this.selected,
    required this.checked,
    required this.isWrongSpot,
    this.onTap,
  });

  final String text;
  final bool isPunctuation;
  final bool selected;
  final bool checked;
  final bool isWrongSpot;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    if (isPunctuation) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
      );
    }
    Color border = cs.outlineVariant;
    Color bg = cs.surface;
    Color fg = cs.onSurface;
    if (checked) {
      if (isWrongSpot) {
        border = success;
        bg = success.withValues(alpha: 0.14);
        fg = success;
      } else if (selected) {
        border = cs.error;
        bg = cs.error.withValues(alpha: 0.14);
        fg = cs.error;
      }
    } else if (selected) {
      border = cs.primary;
      bg = cs.primary.withValues(alpha: 0.12);
      fg = cs.primary;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border, width: 1.4),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ Typed

class _TypedTranslationView extends StatefulWidget {
  const _TypedTranslationView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.targetLang,
    required this.onChecked,
  });
  final TypedTranslationExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final String targetLang;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_TypedTranslationView> createState() => _TypedTranslationViewState();
}

class _TypedTranslationViewState extends State<_TypedTranslationView> {
  final TextEditingController _controller = TextEditingController();
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted && !_checked) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  void _check() {
    if (_checked) return;
    final correct = widget.exercise.isCorrect(_controller.text);
    setState(() => _checked = true);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${widget.exercise.meaning}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Type the meaning'),
        _PromptCard(
          child: Row(
            children: [
              Expanded(
                child: Center(
                  child: _drillText(
                    exercise.word.word,
                    textAlign: TextAlign.center,
                    lookup: widget.lookup,
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
              _speakButton(
                key: const ValueKey('drill-speak-prompt'),
                speak: widget.speak,
                text: exercise.word.word,
                lang: widget.targetLang,
                size: 22,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        TextField(
          key: const ValueKey('typed-input'),
          controller: _controller,
          enabled: !_checked,
          autofocus: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _check(),
          decoration: InputDecoration(
            labelText: 'Meaning',
            hintText: 'Type the meaning',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
          ),
        ),
        if (!_checked) ...[
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const ValueKey('typed-check'),
              onPressed: _controller.text.trim().isEmpty ? null : _check,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              child: const Text(
                'Check',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ----------------------------------------------------------------- Dialogue

class _DialogueView extends StatefulWidget {
  const _DialogueView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.onChecked,
  });
  final DialogueExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_DialogueView> createState() => _DialogueViewState();
}

class _DialogueViewState extends State<_DialogueView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${exercise.answer}',
      speakText: exercise.answer,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Complete the dialogue'),
        _PromptCard(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < exercise.lines.length; i++) ...[
                _DialogueLine(
                  key: ValueKey('dialogue-line-$i'),
                  line: exercise.lines[i],
                  fallbackSpeaker: i.isEven ? 'A' : 'B',
                  missing: i == exercise.blankIndex,
                  lookup: widget.lookup,
                ),
                if (i != exercise.lines.length - 1) const SizedBox(height: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('dialogue-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 9),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

class _DialogueLine extends StatelessWidget {
  const _DialogueLine({
    super.key,
    required this.line,
    required this.fallbackSpeaker,
    required this.missing,
    required this.lookup,
  });
  final DrillSentence line;
  final String fallbackSpeaker;
  final bool missing;
  final DrillLookupHost? lookup;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final speaker = line.speaker.isEmpty ? fallbackSpeaker : line.speaker;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Text(
            speaker,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: cs.onPrimaryContainer,
            ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (missing)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cs.primary, width: 1.4),
                  ),
                  child: Text(
                    'Choose the missing line',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                    ),
                  ),
                )
              else ...[
                _drillText(
                  line.target,
                  lookup: lookup,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                    color: cs.onSurface,
                  ),
                ),
                if (line.native.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Text(
                      line.native,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// -------------------------------------------------------------------- Story

class _StoryFillView extends StatefulWidget {
  const _StoryFillView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.onChecked,
  });
  final StoryFillExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_StoryFillView> createState() => _StoryFillViewState();
}

class _StoryFillViewState extends State<_StoryFillView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${exercise.answer}',
      speakText: exercise.lines[exercise.blankLineIndex].target,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    final exercise = widget.exercise;
    final isJa = exercise.targetLang.trim().toLowerCase() == 'ja';
    final chosen = _selected == null ? null : exercise.options[_selected!];
    final blankColor = _selected == null
        ? cs.outlineVariant
        : _selected == exercise.correctIndex
        ? success
        : cs.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Story — fill in the missing word'),
        _PromptCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < exercise.lines.length; i++) ...[
                if (i == exercise.blankLineIndex) ...[
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: isJa ? 0 : 5,
                    runSpacing: 6,
                    children: [
                      for (var j = 0; j < exercise.lineTokens.length; j++)
                        if (j == exercise.blankTokenIndex)
                          Container(
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            constraints: const BoxConstraints(minWidth: 58),
                            decoration: BoxDecoration(
                              color: blankColor.withValues(
                                alpha: _selected == null ? 0.12 : 0.2,
                              ),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: blankColor, width: 1.4),
                            ),
                            child: Text(
                              chosen ?? '____',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: _selected == null
                                    ? cs.onSurfaceVariant
                                    : (_selected == exercise.correctIndex
                                          ? success
                                          : cs.error),
                              ),
                            ),
                          )
                        else
                          _drillText(
                            exercise.lineTokens[j],
                            lookup: widget.lookup,
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                              height: 1.35,
                              color: cs.onSurface,
                            ),
                          ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    exercise.native,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ] else ...[
                  _drillText(
                    exercise.lines[i].target,
                    lookup: widget.lookup,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    exercise.lines[i].native,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
                if (i != exercise.lines.length - 1) const SizedBox(height: 9),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('story-fill-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 9),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

class _StoryComprehensionView extends StatefulWidget {
  const _StoryComprehensionView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.onChecked,
  });
  final StoryComprehensionExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_StoryComprehensionView> createState() =>
      _StoryComprehensionViewState();
}

class _StoryComprehensionViewState extends State<_StoryComprehensionView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${exercise.answer}',
      speakText: exercise.answer,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Story — choose the matching line'),
        _PromptCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < exercise.lines.length; i++) ...[
                _drillText(
                  exercise.lines[i].target,
                  lookup: widget.lookup,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                    color: cs.onSurface,
                  ),
                ),
                if (i != exercise.lines.length - 1) const SizedBox(height: 7),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          child: Text(
            'Which line means: “${exercise.question}”',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('story-mc-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 9),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

// --------------------------------------------------------- Particle / article

class _ParticleView extends StatefulWidget {
  const _ParticleView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.onChecked,
  });
  final ParticleExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_ParticleView> createState() => _ParticleViewState();
}

class _ParticleViewState extends State<_ParticleView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${exercise.answer}',
      speakText: exercise.target,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    final exercise = widget.exercise;
    final isJa = exercise.targetLang.trim().toLowerCase() == 'ja';
    final chosen = _selected == null ? null : exercise.options[_selected!];
    final blankColor = _selected == null
        ? cs.outlineVariant
        : _selected == exercise.correctIndex
        ? success
        : cs.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Choose the missing particle / article'),
        _PromptCard(
          child: Column(
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: isJa ? 0 : 5,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < exercise.tokens.length; i++)
                    if (i == exercise.blankIndex)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        constraints: const BoxConstraints(minWidth: 54),
                        decoration: BoxDecoration(
                          color: blankColor.withValues(
                            alpha: _selected == null ? 0.12 : 0.2,
                          ),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: blankColor, width: 1.5),
                        ),
                        child: Text(
                          chosen ?? '____',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _selected == null
                                ? cs.onSurfaceVariant
                                : (_selected == exercise.correctIndex
                                      ? success
                                      : cs.error),
                          ),
                        ),
                      )
                    else
                      _drillText(
                        exercise.tokens[i],
                        lookup: widget.lookup,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                          color: cs.onSurface,
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                exercise.native,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('particle-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

// ------------------------------------------------------------- Conjugation

class _ConjugationView extends StatefulWidget {
  const _ConjugationView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.onChecked,
  });
  final ConjugationExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_ConjugationView> createState() => _ConjugationViewState();
}

class _ConjugationViewState extends State<_ConjugationView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${exercise.form}',
      speakText: exercise.form,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Choose the correct form'),
        _PromptCard(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Center(
                      child: _drillText(
                        exercise.word.word,
                        textAlign: TextAlign.center,
                        lookup: widget.lookup,
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ),
                  _speakButton(
                    key: const ValueKey('drill-speak-prompt'),
                    speak: widget.speak,
                    text: exercise.word.word,
                    lang: exercise.targetLang,
                    size: 22,
                  ),
                ],
              ),
              if (exercise.word.reading.isNotEmpty &&
                  exercise.word.reading != exercise.word.word)
                Text(
                  exercise.word.reading,
                  style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
                ),
              const SizedBox(height: 4),
              Text(
                exercise.meaning,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Form: ${exercise.label}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('conj-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

// ---------------------------------------------------------------- Listening

class _ListeningView extends StatefulWidget {
  const _ListeningView({
    super.key,
    required this.exercise,
    required this.speak,
    required this.onChecked,
  });
  final ListeningExercise exercise;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_ListeningView> createState() => _ListeningViewState();
}

class _ListeningViewState extends State<_ListeningView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct
          ? exercise.prompt
          : 'Answer: ${exercise.options[exercise.correctIndex]}\n${exercise.prompt}',
      speakText: exercise.prompt,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PromptTitle(
          exercise.isSentence
              ? 'Listen and choose the translation'
              : 'Listen and choose the meaning',
        ),
        _PromptCard(
          child: Column(
            children: [
              IconButton(
                key: const ValueKey('listening-play'),
                iconSize: 52,
                color: cs.primary,
                tooltip: 'Play audio',
                onPressed: widget.speak == null
                    ? null
                    : () => unawaited(
                        widget.speak!(exercise.prompt, exercise.targetLang),
                      ),
                icon: const Icon(Icons.volume_up_rounded),
              ),
              const SizedBox(height: 4),
              Text(
                _selected == null ? 'Tap to hear it again' : exercise.prompt,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: _selected == null ? 13 : 20,
                  fontWeight: _selected == null
                      ? FontWeight.w500
                      : FontWeight.w700,
                  color: _selected == null ? cs.onSurfaceVariant : cs.onSurface,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('listening-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

// ----------------------------------------------------------- Typed sentence

class _TypedSentenceView extends StatefulWidget {
  const _TypedSentenceView({
    super.key,
    required this.exercise,
    required this.speak,
    required this.nativeLang,
    required this.onChecked,
  });
  final TypedSentenceExercise exercise;
  final DrillSpeak? speak;
  final String nativeLang;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_TypedSentenceView> createState() => _TypedSentenceViewState();
}

class _TypedSentenceViewState extends State<_TypedSentenceView> {
  final TextEditingController _controller = TextEditingController();
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted && !_checked) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  void _check() {
    if (_checked) return;
    final exercise = widget.exercise;
    final correct = exercise.isCorrect(_controller.text);
    setState(() => _checked = true);
    widget.onChecked(
      correct,
      correction: correct ? exercise.target : 'Answer: ${exercise.target}',
      speakText: exercise.target,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Write the sentence'),
        _PromptCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Center(
                  child: Text(
                    exercise.prompt,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      height: 1.35,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
              _speakButton(
                key: const ValueKey('drill-speak-native-prompt'),
                speak: widget.speak,
                text: exercise.prompt,
                lang: widget.nativeLang,
                size: 22,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        TextField(
          key: const ValueKey('typed-sentence-input'),
          controller: _controller,
          enabled: !_checked,
          autofocus: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _check(),
          decoration: InputDecoration(
            labelText: 'Translation',
            hintText: 'Type the sentence',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
          ),
        ),
        if (!_checked) ...[
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const ValueKey('typed-sentence-check'),
              onPressed: _controller.text.trim().isEmpty ? null : _check,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              child: const Text(
                'Check',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------- Meaning to word

class _MeaningChoiceView extends StatefulWidget {
  const _MeaningChoiceView({
    super.key,
    required this.exercise,
    required this.speak,
    required this.targetLang,
    required this.onChecked,
  });
  final MeaningChoiceExercise exercise;
  final DrillSpeak? speak;
  final String targetLang;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_MeaningChoiceView> createState() => _MeaningChoiceViewState();
}

class _MeaningChoiceViewState extends State<_MeaningChoiceView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct
          ? null
          : 'Answer: ${exercise.options[exercise.correctIndex]}',
      speakText: exercise.options[exercise.correctIndex],
      speakLang: widget.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Which word means this?'),
        _PromptCard(
          child: Column(
            children: [
              Text(
                exercise.word.meaning,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  height: 1.3,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                exercise.word.pos,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('meaning-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

// ---------------------------------------------------------- Typed cloze

class _TypedClozeView extends StatefulWidget {
  const _TypedClozeView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.onChecked,
  });
  final TypedClozeExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_TypedClozeView> createState() => _TypedClozeViewState();
}

class _TypedClozeViewState extends State<_TypedClozeView> {
  final TextEditingController _controller = TextEditingController();
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted && !_checked) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  void _check() {
    if (_checked) return;
    final exercise = widget.exercise;
    final correct = exercise.isCorrect(_controller.text);
    setState(() => _checked = true);
    widget.onChecked(
      correct,
      correction: correct ? null : 'Answer: ${exercise.answer}',
      speakText: exercise.target,
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    final isJa = exercise.targetLang.trim().toLowerCase() == 'ja';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Type the missing word'),
        _PromptCard(
          child: Column(
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: isJa ? 0 : 5,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < exercise.tokens.length; i++)
                    if (i == exercise.blankIndex)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        constraints: const BoxConstraints(minWidth: 70),
                        decoration: BoxDecoration(
                          color: cs.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: cs.primary, width: 1.5),
                        ),
                        child: Text(
                          _checked ? exercise.answer : '____',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _checked ? cs.primary : cs.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      _drillText(
                        exercise.tokens[i],
                        lookup: widget.lookup,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                          color: cs.onSurface,
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                exercise.native,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('typed-cloze-input'),
          controller: _controller,
          enabled: !_checked,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _check(),
          decoration: InputDecoration(
            labelText: 'Missing word',
            hintText: 'Type the missing word',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadii.control),
            ),
          ),
        ),
        if (!_checked) ...[
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const ValueKey('typed-cloze-check'),
              onPressed: _controller.text.trim().isEmpty ? null : _check,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              child: const Text(
                'Check',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------ Sentence matching

class _SentenceMatchTile {
  _SentenceMatchTile({
    required this.pairId,
    required this.text,
    required this.isTarget,
  });
  final int pairId;
  final String text;
  final bool isTarget;
}

class _SentenceMatchView extends StatefulWidget {
  const _SentenceMatchView({
    super.key,
    required this.exercise,
    required this.targetLang,
    required this.speak,
    required this.onChecked,
    required this.onWrongPair,
    this.random,
  });
  final SentenceMatchExercise exercise;
  final String targetLang;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;
  final VoidCallback onWrongPair;
  final Random? random;

  @override
  State<_SentenceMatchView> createState() => _SentenceMatchViewState();
}

class _SentenceMatchViewState extends State<_SentenceMatchView> {
  late final List<_SentenceMatchTile> _tiles;
  final Set<int> _matched = {};
  final Set<int> _wrong = {};
  int? _selected;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    final tiles = <_SentenceMatchTile>[];
    for (var i = 0; i < widget.exercise.pairs.length; i++) {
      tiles.add(
        _SentenceMatchTile(
          pairId: i,
          text: widget.exercise.pairs[i].target,
          isTarget: true,
        ),
      );
      tiles.add(
        _SentenceMatchTile(
          pairId: i,
          text: widget.exercise.pairs[i].native,
          isTarget: false,
        ),
      );
    }
    tiles.shuffle(widget.random ?? Random());
    _tiles = tiles;
  }

  void _tap(int index) {
    if (_locked || _matched.contains(index) || _wrong.contains(index)) return;
    if (_selected == null) {
      setState(() => _selected = index);
      return;
    }
    if (_selected == index) {
      setState(() => _selected = null);
      return;
    }
    final first = _selected!;
    if (_tiles[first].pairId == _tiles[index].pairId) {
      setState(() {
        _matched.addAll([first, index]);
        _selected = null;
      });
      if (_matched.length == _tiles.length) {
        _locked = true;
        widget.onChecked(true);
      }
      return;
    }
    widget.onWrongPair();
    setState(() {
      _wrong.addAll([first, index]);
      _selected = null;
    });
    Future<void>.delayed(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      setState(() => _wrong.clear());
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Match the sentences'),
        LayoutBuilder(
          builder: (context, constraints) {
            final tileWidth = (constraints.maxWidth - 12) / 2;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < _tiles.length; i++)
                  SizedBox(
                    width: tileWidth,
                    child: _buildTile(i, cs, success),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildTile(int index, ColorScheme cs, Color success) {
    final tile = _tiles[index];
    final matched = _matched.contains(index);
    final wrong = _wrong.contains(index);
    final selected = _selected == index;
    final bg = matched
        ? success.withValues(alpha: 0.15)
        : wrong
        ? cs.error.withValues(alpha: 0.15)
        : selected
        ? cs.primary.withValues(alpha: 0.14)
        : cs.surface;
    final border = matched
        ? success
        : wrong
        ? cs.error
        : selected
        ? cs.primary
        : cs.outlineVariant;
    final fg = matched
        ? success
        : wrong
        ? cs.error
        : selected
        ? cs.primary
        : cs.onSurface;
    return Semantics(
      button: !matched && !_locked,
      child: GestureDetector(
        key: ValueKey('sentence-match-tile-$index'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _tap(index),
        child: AnimatedContainer(
          duration: AppMotion.durationFor(context, AppMotion.quick),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          constraints: const BoxConstraints(minHeight: 72),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.control),
            border: Border.all(color: border, width: 1.6),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  tile.text,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: tile.isTarget ? 18 : 15,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: fg,
                  ),
                ),
              ),
              if (tile.isTarget && widget.speak != null)
                _speakButton(
                  key: ValueKey('sentence-match-speak-$index'),
                  speak: widget.speak,
                  text: tile.text,
                  lang: widget.targetLang,
                  size: 18,
                  tooltip: 'Hear sentence',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------- Grammar choice

class _GrammarChoiceView extends StatefulWidget {
  const _GrammarChoiceView({
    super.key,
    required this.exercise,
    required this.lookup,
    required this.speak,
    required this.nativeLang,
    required this.onChecked,
  });
  final GrammarChoiceExercise exercise;
  final DrillLookupHost? lookup;
  final DrillSpeak? speak;
  final String nativeLang;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_GrammarChoiceView> createState() => _GrammarChoiceViewState();
}

class _GrammarChoiceViewState extends State<_GrammarChoiceView> {
  int? _selected;

  void _pick(int index) {
    if (_selected != null) return;
    final exercise = widget.exercise;
    final correct = index == exercise.correctIndex;
    setState(() => _selected = index);
    widget.onChecked(
      correct,
      correction: correct
          ? exercise.options[exercise.correctIndex]
          : 'Answer: ${exercise.options[exercise.correctIndex]}',
      speakText: exercise.options[exercise.correctIndex],
      speakLang: exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final exercise = widget.exercise;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Which sentence is correct?'),
        _PromptCard(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  exercise.prompt,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                    color: cs.onSurface,
                  ),
                ),
              ),
              _speakButton(
                key: const ValueKey('drill-speak-native-prompt'),
                speak: widget.speak,
                text: exercise.prompt,
                lang: widget.nativeLang,
                size: 22,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (var i = 0; i < exercise.options.length; i++) ...[
          _OptionTile(
            key: ValueKey('grammar-option-$i'),
            text: exercise.options[i],
            state: _optionState(i, exercise.correctIndex),
            onTap: _selected == null ? () => _pick(i) : null,
          ),
          if (i != exercise.options.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  _OptionState _optionState(int index, int correctIndex) {
    if (_selected == null) return _OptionState.idle;
    if (index == correctIndex) return _OptionState.correct;
    if (index == _selected) return _OptionState.wrong;
    return _OptionState.dimmed;
  }
}

// -------------------------------------------------------- Listen and tap

class _ListenTapView extends StatefulWidget {
  const _ListenTapView({
    super.key,
    required this.exercise,
    required this.speak,
    required this.onChecked,
  });
  final ListenTapExercise exercise;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;

  @override
  State<_ListenTapView> createState() => _ListenTapViewState();
}

class _ListenTapViewState extends State<_ListenTapView> {
  final List<int> _selected = [];
  bool _checked = false;
  bool _correct = false;

  void _add(int bankIndex) {
    if (_checked || _selected.contains(bankIndex)) return;
    setState(() => _selected.add(bankIndex));
  }

  void _removeAt(int answerIndex) {
    if (_checked || answerIndex < 0 || answerIndex >= _selected.length) return;
    setState(() => _selected.removeAt(answerIndex));
  }

  List<String> get _answerTokens => [
    for (final i in _selected) widget.exercise.bank[i],
  ];

  void _check() {
    if (_checked || _selected.isEmpty) return;
    final chosen = _answerTokens;
    final expected = widget.exercise.tokens;
    var same = chosen.length == expected.length;
    if (same) {
      for (var i = 0; i < expected.length; i++) {
        if (chosen[i] != expected[i]) {
          same = false;
          break;
        }
      }
    }
    setState(() {
      _checked = true;
      _correct = same;
    });
    widget.onChecked(
      same,
      correction: same
          ? widget.exercise.target
          : 'Answer: ${widget.exercise.target}',
      speakText: widget.exercise.target,
      speakLang: widget.exercise.targetLang,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    final exercise = widget.exercise;
    final borderColor = !_checked
        ? cs.outlineVariant
        : _correct
        ? success
        : cs.error;
    final answerBg = !_checked
        ? cs.surfaceContainerLow
        : _correct
        ? success.withValues(alpha: 0.12)
        : _mistakeSoft(context, cs);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Tap what you hear'),
        _PromptCard(
          child: Column(
            children: [
              IconButton(
                key: const ValueKey('listen-tap-play'),
                iconSize: 46,
                color: cs.primary,
                tooltip: 'Play audio',
                onPressed: widget.speak == null
                    ? null
                    : () => unawaited(
                        widget.speak!(exercise.target, exercise.targetLang),
                      ),
                icon: const Icon(Icons.volume_up_rounded),
              ),
              const SizedBox(height: 2),
              Text(
                _checked ? exercise.target : 'Tap the words in order',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: _checked ? 19 : 13,
                  fontWeight: _checked ? FontWeight.w700 : FontWeight.w500,
                  color: _checked ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        DragTarget<int>(
          onWillAcceptWithDetails: (details) =>
              !_checked && !_selected.contains(details.data),
          onAcceptWithDetails: (details) => _add(details.data),
          builder: (context, candidateData, rejectedData) {
            final dragging = candidateData.isNotEmpty;
            return AnimatedContainer(
              duration: AppMotion.durationFor(context, AppMotion.quick),
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 74),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: answerBg,
                borderRadius: BorderRadius.circular(AppRadii.card),
                border: Border.all(
                  color: dragging ? cs.primary : borderColor,
                  width: dragging ? 2 : 1.5,
                ),
              ),
              child: _selected.isEmpty
                  ? Center(
                      child: Text(
                        'Tap the words in order',
                        style: TextStyle(
                          fontSize: 14,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    )
                  : Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < _selected.length; i++)
                          _WordChip(
                            key: ValueKey('listen-answer-$i'),
                            text: exercise.bank[_selected[i]],
                            onTap: _checked ? null : () => _removeAt(i),
                            backgroundColor: _checked
                                ? (_correct
                                      ? success.withValues(alpha: 0.18)
                                      : cs.error.withValues(alpha: 0.16))
                                : cs.surface,
                            borderColor: _checked
                                ? (_correct ? success : cs.error)
                                : cs.outlineVariant,
                          ),
                      ],
                    ),
            );
          },
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            for (var i = 0; i < exercise.bank.length; i++)
              if (!_selected.contains(i))
                Draggable<int>(
                  data: i,
                  maxSimultaneousDrags: _checked ? 0 : 1,
                  feedback: Material(
                    color: Colors.transparent,
                    child: _WordChip(text: exercise.bank[i]),
                  ),
                  childWhenDragging: Opacity(
                    opacity: 0.25,
                    child: _WordChip(text: exercise.bank[i]),
                  ),
                  child: _WordChip(
                    key: ValueKey('listen-bank-$i'),
                    text: exercise.bank[i],
                    onTap: _checked ? null : () => _add(i),
                    backgroundColor: cs.surface,
                  ),
                ),
          ],
        ),
        if (!_checked) ...[
          const SizedBox(height: 22),
          SizedBox(
            height: 48,
            child: FilledButton(
              key: const ValueKey('custom-drill-check'),
              onPressed: _selected.isEmpty ? null : _check,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
              ),
              child: const Text(
                'Check',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------------- Match pairs

class _MatchTile {
  _MatchTile({
    required this.pairId,
    required this.text,
    required this.isTarget,
  });
  final int pairId;
  final String text;
  final bool isTarget;
}

class _MatchPairsView extends StatefulWidget {
  const _MatchPairsView({
    super.key,
    required this.exercise,
    required this.targetLang,
    required this.speak,
    required this.onChecked,
    required this.onWrongPair,
    this.random,
  });
  final MatchPairsExercise exercise;
  final String targetLang;
  final DrillSpeak? speak;
  final void Function(
    bool correct, {
    String? correction,
    String? speakText,
    String? speakLang,
  })
  onChecked;
  final VoidCallback onWrongPair;
  final Random? random;

  @override
  State<_MatchPairsView> createState() => _MatchPairsViewState();
}

class _MatchPairsViewState extends State<_MatchPairsView> {
  late final List<_MatchTile> _tiles;
  final Set<int> _matched = {};
  final Set<int> _wrong = {};
  int? _selected;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    final tiles = <_MatchTile>[];
    for (var i = 0; i < widget.exercise.pairs.length; i++) {
      tiles.add(
        _MatchTile(
          pairId: i,
          text: widget.exercise.pairs[i].word,
          isTarget: true,
        ),
      );
      tiles.add(
        _MatchTile(
          pairId: i,
          text: widget.exercise.pairs[i].meaning,
          isTarget: false,
        ),
      );
    }
    tiles.shuffle(widget.random ?? Random());
    _tiles = tiles;
  }

  void _tap(int index) {
    if (_locked || _matched.contains(index) || _wrong.contains(index)) return;
    if (_selected == null) {
      setState(() => _selected = index);
      return;
    }
    if (_selected == index) {
      setState(() => _selected = null);
      return;
    }
    final first = _selected!;
    if (_tiles[first].pairId == _tiles[index].pairId) {
      setState(() {
        _matched.addAll([first, index]);
        _selected = null;
      });
      if (_matched.length == _tiles.length) {
        _locked = true;
        widget.onChecked(true);
      }
      return;
    }
    widget.onWrongPair();
    setState(() {
      _wrong.addAll([first, index]);
      _selected = null;
    });
    Future<void>.delayed(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      setState(() => _wrong.clear());
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final success = _successColor(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PromptTitle('Match the pairs'),
        LayoutBuilder(
          builder: (context, constraints) {
            final tileWidth = (constraints.maxWidth - 12) / 2;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (var i = 0; i < _tiles.length; i++)
                  SizedBox(width: tileWidth, child: _buildTile(i, cs, success)),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildTile(int index, ColorScheme cs, Color success) {
    final tile = _tiles[index];
    final matched = _matched.contains(index);
    final wrong = _wrong.contains(index);
    final selected = _selected == index;
    final bg = matched
        ? success.withValues(alpha: 0.15)
        : wrong
        ? cs.error.withValues(alpha: 0.15)
        : selected
        ? cs.primary.withValues(alpha: 0.14)
        : cs.surface;
    final border = matched
        ? success
        : wrong
        ? cs.error
        : selected
        ? cs.primary
        : cs.outlineVariant;
    final fg = matched
        ? success
        : wrong
        ? cs.error
        : selected
        ? cs.primary
        : cs.onSurface;
    return Semantics(
      button: !matched && !_locked,
      child: GestureDetector(
        key: ValueKey('match-tile-$index'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _tap(index),
        child: AnimatedContainer(
          duration: AppMotion.durationFor(context, AppMotion.quick),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          constraints: const BoxConstraints(minHeight: 64),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.control),
            border: Border.all(color: border, width: 1.6),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  tile.text,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: tile.isTarget ? 21 : 16,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: fg,
                  ),
                ),
              ),
              if (tile.isTarget && widget.speak != null)
                _speakButton(
                  key: ValueKey('match-speak-$index'),
                  speak: widget.speak,
                  text: tile.text,
                  lang: widget.targetLang,
                  size: 18,
                  tooltip: 'Hear ${tile.text}',
                ),
            ],
          ),
        ),
      ),
    );
  }
}
