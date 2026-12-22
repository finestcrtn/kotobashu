// Study page (Phase 12) — full-page Anki-like front → Reveal → Again/Hard/Good/Easy.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/app_toast.dart';
import '../lookup/dictionary_data.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/popup_placement.dart';
import '../lookup/word_lookup_popup.dart';
import '../lookup/word_resolver.dart';
import '../../core/theme/app_theme.dart';

import 'card_editor_page.dart';
import 'kanji_cards.dart';
import 'srs_card.dart';
import 'srs_scheduler.dart';
import 'srs_store.dart';

class StudyPage extends StatefulWidget {
  const StudyPage({
    super.key,
    required this.store,
    this.scheduler = const SrsScheduler(),
    this.languageCode,
    this.category,
    this.scheduledCategory = false,
    this.kanjiMode = false,
    this.lookupResolver,
    this.onSpeakWord,
  });
  final SrsStore store;
  final SrsScheduler scheduler;

  /// When set, only cards with this stored language code are studied.
  final String? languageCode;

  /// A category filter. By default a category is review-only (e.g. "How to
  /// say" phrases): cards are never scheduled, just shown front → Reveal →
  /// rating and removed from the queue. Set [scheduledCategory] to study the
  /// category's cards with the normal SRS schedule instead.
  final SrsCardCategory? category;

  /// When true with [category], cards are scheduled normally (due/learn/new)
  /// instead of being shown in the review-only queue.
  final bool scheduledCategory;

  /// Derive one review card per kanji from the Japanese vocabulary deck. Each
  /// card's back is rebuilt from the deck (all words containing that kanji)
  /// plus the kanji's normal dictionary lookup.
  final bool kanjiMode;

  /// Active-pair lookup backend used in kanji review for the kanji's own
  /// dictionary entry and tapped deck words.
  final WordResolver? lookupResolver;

  /// Optional callback for the speaker button on a revealed card. The card's
  /// own language code is passed, which may differ from the active pair.
  final Future<void> Function(String word, String languageCode)? onSpeakWord;

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  late List<SrsCard> _queue;
  int _idx = 0;
  bool _revealed = false;
  bool _isReviewMode = false;
  bool _revealPressed = false;

  /// Lookup state for the current kanji card's own entry (shown inline on
  /// the back). Reset whenever the reviewed card changes.
  LookupResult? _kanjiLookup;
  String? _kanjiLookupFor;
  int _kanjiLookupGen = 0;

  /// Word-lookup popup opened by tapping a word on a kanji card's back.
  final GlobalKey _wordPopupKey = GlobalKey();
  OverlayEntry? _wordLookupOverlay;
  LookupResult? _wordLookupActive;
  Rect? _wordLookupAnchor;
  int _wordLookupGen = 0;

  @override
  void initState() {
    super.initState();
    _buildQueue();
  }

  @override
  void dispose() {
    _kanjiLookupGen++;
    _wordLookupGen++;
    _wordLookupOverlay?.remove();
    _wordLookupOverlay = null;
    super.dispose();
  }

  void _buildQueue() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (widget.kanjiMode) {
      _queue = buildKanjiCards(widget.store);
      _idx = 0;
      _revealed = false;
      _isReviewMode = true;
      return;
    }
    final reviewCategory = widget.category != null && !widget.scheduledCategory
        ? widget.category
        : null;
    final scheduledCategory =
        widget.category != null && widget.scheduledCategory
        ? widget.category
        : null;
    if (reviewCategory != null) {
      _queue = widget.store.cardsByCategory(reviewCategory).toList();
      _queue.shuffle();
      _idx = 0;
      _revealed = false;
      _isReviewMode = true;
      return;
    }
    bool matches(SrsCard c) =>
        (widget.languageCode == null ||
            c.languageCode == widget.languageCode) &&
        (scheduledCategory == null || c.category == scheduledCategory);
    final learn = widget.store
        .learnCards(limit: 200, category: scheduledCategory)
        .where(matches)
        .toList();
    final dueReview = widget.store
        .dueReviewCards(now, limit: 200, category: scheduledCategory)
        .where(matches)
        .toList();
    final news = widget.store
        .newCards(limit: 20, category: scheduledCategory)
        .where(matches)
        .toList();
    final seen = <int>{};
    _queue = [];
    for (final c in [...learn, ...dueReview, ...news]) {
      if (seen.add(c.id)) _queue.add(c);
    }
    if (_queue.isEmpty) {
      _queue = widget.store.allCards().where(matches).toList();
      _queue.shuffle();
      _isReviewMode = _queue.isNotEmpty;
    } else {
      _isReviewMode = false;
      _queue.sort((a, b) {
        final aIsLearn =
            a.state == SrsCardState.learning ||
            a.state == SrsCardState.relearning;
        final bIsLearn =
            b.state == SrsCardState.learning ||
            b.state == SrsCardState.relearning;
        if (aIsLearn != bIsLearn) return aIsLearn ? -1 : 1;
        return a.due.compareTo(b.due);
      });
    }
    _idx = 0;
    _revealed = false;
  }

  void _resetLookupState() {
    _kanjiLookupGen++;
    _kanjiLookup = null;
    _kanjiLookupFor = null;
    _wordLookupGen++;
    _wordLookupOverlay?.remove();
    _wordLookupOverlay = null;
    _wordLookupActive = null;
    _wordLookupAnchor = null;
  }

  /// Reveal the current card. Kanji cards start their definition lookup at
  /// the same moment so the normal dictionary card appears on the back.
  void _reveal() {
    if (_revealed) return;
    final card = _queue[_idx];
    setState(() {
      _revealPressed = false;
      _revealed = true;
      if (widget.kanjiMode) {
        _kanjiLookup = null;
        _kanjiLookupFor = card.expression;
      }
    });
    if (widget.kanjiMode) _resolveKanjiLookup(card.expression);
  }

  void _resolveKanjiLookup(String kanji) {
    final resolver = widget.lookupResolver;
    if (resolver == null) return;
    final gen = ++_kanjiLookupGen;
    final sync = resolver.resolveSync(kanji, 0);
    if (sync != null) {
      if (!mounted || gen != _kanjiLookupGen || _kanjiLookupFor != kanji) {
        return;
      }
      setState(() => _kanjiLookup = sync);
      return;
    }
    if (resolver.isKnownMiss(kanji, 0)) {
      if (!mounted || gen != _kanjiLookupGen || _kanjiLookupFor != kanji) {
        return;
      }
      setState(() {
        _kanjiLookup = LookupResult.noDefinition(
          kanji,
          0,
          kanji.length,
          'Japanese',
        );
      });
      return;
    }
    if (!mounted || gen != _kanjiLookupGen || _kanjiLookupFor != kanji) return;
    setState(() {
      _kanjiLookup = LookupResult.loading(kanji, 0, kanji.length);
    });
    unawaited(_resolveKanjiLookupAsync(kanji, gen));
  }

  Future<void> _resolveKanjiLookupAsync(String kanji, int gen) async {
    LookupResult? result;
    try {
      result = await widget.lookupResolver!.resolveAsync(kanji, 0);
    } catch (_) {
      if (!mounted || gen != _kanjiLookupGen || _kanjiLookupFor != kanji) {
        return;
      }
      setState(() {
        _kanjiLookup = LookupResult.lookupError(
          kanji,
          0,
          kanji.length,
          'Could not reach the service',
        );
      });
      return;
    }
    if (!mounted || gen != _kanjiLookupGen || _kanjiLookupFor != kanji) return;
    setState(() {
      _kanjiLookup =
          result ??
          LookupResult.noDefinition(kanji, 0, kanji.length, 'Japanese');
    });
  }

  void _dismissWordLookup() {
    _wordLookupGen++;
    _wordLookupOverlay?.remove();
    _wordLookupOverlay = null;
    _wordLookupActive = null;
    _wordLookupAnchor = null;
  }

  void _lookupKanjiWord(String word, Rect anchor) {
    final resolver = widget.lookupResolver;
    if (resolver == null) {
      showAppToast(
        context,
        'Lookup is not ready yet',
        icon: Icons.hourglass_empty_rounded,
      );
      return;
    }
    _dismissWordLookup();
    final gen = _wordLookupGen;
    final sync = resolver.resolveSync(word, 0);
    if (sync != null) {
      _showWordLookup(sync, anchor);
      return;
    }
    if (resolver.isKnownMiss(word, 0)) {
      showAppToast(
        context,
        'No definition for $word',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    if (resolver.showsLoadingCard) {
      _showWordLookup(LookupResult.loading(word, 0, word.length), anchor);
    }
    unawaited(_resolveWordLookupAsync(word, anchor, gen));
  }

  Future<void> _resolveWordLookupAsync(
    String word,
    Rect anchor,
    int gen,
  ) async {
    LookupResult? result;
    try {
      result = await widget.lookupResolver!.resolveAsync(word, 0);
    } catch (_) {
      if (!mounted || gen != _wordLookupGen) return;
      _showWordLookup(
        LookupResult.lookupError(
          word,
          0,
          word.length,
          'Could not reach the service',
        ),
        anchor,
      );
      return;
    }
    if (!mounted || gen != _wordLookupGen) return;
    if (result == null) {
      _dismissWordLookup();
      showAppToast(
        context,
        'No definition for $word',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
    _showWordLookup(result, anchor);
  }

  void _showWordLookup(LookupResult result, Rect anchor) {
    _wordLookupActive = result;
    _wordLookupAnchor = anchor;
    _refreshWordLookupOverlay();
  }

  void _refreshWordLookupOverlay() {
    _wordLookupOverlay?.remove();
    _wordLookupOverlay = null;
    final result = _wordLookupActive;
    final anchor = _wordLookupAnchor;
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
    final alreadyInDeck =
        isDefinition &&
        widget.store.findByExpression(result.primary.expression) != null;
    _wordLookupOverlay = OverlayEntry(
      builder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismissWordLookup,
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
                  key: _wordPopupKey,
                  result: result,
                  onClose: _dismissWordLookup,
                  alreadyInDeck: alreadyInDeck,
                  onAddToDeck: !isDefinition || alreadyInDeck
                      ? null
                      : () => _addLookupWordToDeck(result),
                  onSpeak: isDefinition && widget.onSpeakWord != null
                      ? () => unawaited(
                          widget.onSpeakWord!(result.primary.expression, 'ja'),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_wordLookupOverlay!);
  }

  Future<void> _addLookupWordToDeck(LookupResult result) async {
    final primary = result.primary;
    if (widget.store.findByExpression(primary.expression) != null) {
      showAppToast(
        context,
        'Already in deck',
        icon: Icons.info_outline_rounded,
      );
      return;
    }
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
    widget.store.insertCard(
      expression: primary.expression,
      reading: primary.reading,
      glossesJson: glosses,
      contextSentence: '',
      nowMs: DateTime.now().millisecondsSinceEpoch,
      languageCode: 'ja',
    );
    if (!mounted) return;
    showAppToast(context, 'Added ${primary.expression} to deck');
    _refreshWordLookupOverlay();
    // A newly added word may also belong to the current kanji's back list.
    setState(() {});
  }

  void _answer(SrsRating rating) {
    _resetLookupState();
    if (_isReviewMode) {
      _idx++;
      if (_idx >= _queue.length) {
        if (mounted) {
          showAppToast(context, 'Done 🎉', icon: Icons.celebration_rounded);
          Navigator.pop(context);
        }
        return;
      }
      setState(() => _revealed = false);
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final card = _queue[_idx];
    final next = widget.scheduler.answer(card, rating, now);
    widget.store.updateCard(next);
    final isGraduated = next.state == SrsCardState.review;
    if (isGraduated && next.due > now + 60 * 1000) {
      _queue.removeAt(_idx);
      if (_idx >= _queue.length && _queue.isNotEmpty) _idx = 0;
    } else if (!isGraduated && _queue.length == 1 && next.due > now + 5000) {
      _queue.removeAt(_idx);
    } else {
      _queue[_idx] = next;
      _queue.sort((a, b) {
        final aIsLearn =
            a.state == SrsCardState.learning ||
            a.state == SrsCardState.relearning;
        final bIsLearn =
            b.state == SrsCardState.learning ||
            b.state == SrsCardState.relearning;
        if (aIsLearn != bIsLearn) return aIsLearn ? -1 : 1;
        return a.due.compareTo(b.due);
      });
      final pos = _queue.indexWhere((c) => c.id == next.id);
      if (pos != -1 && pos != _idx) {
        // keep idx
      } else {
        _idx = (_idx + 1) % _queue.length;
      }
    }
    if (_queue.isEmpty) {
      if (mounted) {
        showAppToast(context, 'Done 🎉', icon: Icons.celebration_rounded);
        Navigator.pop(context);
      }
      return;
    }
    setState(() => _revealed = false);
  }

  /// Edit the card currently on screen. The in-memory queue holds immutable
  /// cards, so the saved copy must replace the current entry or the next rating
  /// would persist the old content over the edit.
  Future<void> _editCard() async {
    final saved = await Navigator.push<SrsCard?>(
      context,
      MaterialPageRoute(
        builder: (_) => CardEditorPage(store: widget.store, card: _queue[_idx]),
      ),
    );
    if (!mounted || saved == null) return;
    setState(() => _queue[_idx] = saved);
  }

  String _intervalLabel(int deltaMs) {
    if (deltaMs < 60 * 1000) return '${(deltaMs / 1000).round()}s';
    if (deltaMs < 3600 * 1000) return '${(deltaMs / 60000).round()}m';
    if (deltaMs < 24 * 3600 * 1000) return '${(deltaMs / 3600000).round()}h';
    return '${(deltaMs / (24 * 3600 * 1000)).round()}d';
  }

  /// Back of a kanji review card: the deck's words containing this kanji
  /// (rebuilt from the store on every build, so new words appear
  /// automatically) plus the normal lookup card for the kanji itself.
  Widget _buildKanjiBack(SrsCard card, ColorScheme cs) {
    final kanji = card.expression;
    final words = kanjiWordsInStore(widget.store)[kanji] ?? const <String>[];
    final lookup = _kanjiLookupFor == kanji ? _kanjiLookup : null;
    final hasResolver = widget.lookupResolver != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onSpeakWord != null)
          IconButton(
            key: ValueKey('speak-card-${card.id}'),
            tooltip: 'Hear this kanji in Japanese',
            color: cs.primary,
            icon: const Icon(Icons.volume_up_rounded, size: 26),
            onPressed: () => unawaited(widget.onSpeakWord!(kanji, 'ja')),
          ),
        const SizedBox(height: 4),
        Container(height: 1, color: cs.outlineVariant),
        const SizedBox(height: 12),
        if (words.isNotEmpty) ...[
          Text(
            'Words in your deck',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: cs.onSurfaceVariant,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final word in words)
                _KanjiWordChip(
                  key: ValueKey('kanji-word-$word'),
                  word: word,
                  onTap: (anchor) => _lookupKanjiWord(word, anchor),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (!hasResolver)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Lookup is not available for this pair.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          )
        else if (lookup == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: cs.primary,
              ),
            ),
          )
        else
          WordLookupPopup(
            result: lookup,
            width: double.infinity,
            height: lookup.presentation == LookupCardPresentation.definition
                ? 340
                : 150,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_queue.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Study'), centerTitle: true),
        body: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [cs.surfaceContainerLow, cs.surface],
            ),
          ),
          child: const Center(
            child: Text('No cards due 🎉', style: TextStyle(fontSize: 18)),
          ),
        ),
      );
    }
    final card = _queue[_idx];
    final now = DateTime.now().millisecondsSinceEpoch;
    final previews = widget.scheduler.previewDueDelta(card, now);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${_isReviewMode ? "Review" : "Study"} ${_idx + 1} / ${_queue.length}',
        ),
        centerTitle: true,
      ),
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
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: GestureDetector(
                      onTap: _revealed ? null : _reveal,
                      onTapDown:
                          _revealed || MediaQuery.of(context).disableAnimations
                          ? null
                          : (_) => setState(() => _revealPressed = true),
                      onTapCancel: () {
                        if (_revealPressed) {
                          setState(() => _revealPressed = false);
                        }
                      },
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedScale(
                        scale: _revealPressed ? 0.99 : 1,
                        duration: AppMotion.durationFor(context, AppMotion.tap),
                        curve: Curves.easeOutCubic,
                        child: Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(maxWidth: 480),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 24,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(
                              AppRadii.feature,
                            ),
                            border: Border.all(color: cs.outlineVariant),
                            boxShadow: [
                              BoxShadow(
                                color: cs.shadow.withValues(alpha: 0.12),
                                blurRadius: 20,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: AnimatedSize(
                            duration: AppMotion.durationFor(
                              context,
                              AppMotion.standard,
                            ),
                            curve: AppMotion.standardCurve,
                            alignment: Alignment.topCenter,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_revealed && !widget.kanjiMode)
                                  Align(
                                    alignment: Alignment.topRight,
                                    child: IconButton(
                                      key: const ValueKey('edit-card-in-study'),
                                      tooltip: 'Edit this card',
                                      icon: Icon(
                                        Icons.edit_outlined,
                                        size: 20,
                                        color: cs.primary,
                                      ),
                                      onPressed: _editCard,
                                    ),
                                  ),
                                Text(
                                  card.expression,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 42,
                                    fontWeight: FontWeight.w800,
                                    height: 1.1,
                                  ),
                                ),
                                if (_revealed) ...[
                                  const SizedBox(height: 12),
                                  if (widget.kanjiMode)
                                    _buildKanjiBack(card, cs)
                                  else ...[
                                    Text(
                                      card.reading,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 16,
                                        color: cs.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (_revealed &&
                                        card.languageCode.isNotEmpty &&
                                        widget.onSpeakWord != null)
                                      IconButton(
                                        key: ValueKey('speak-card-${card.id}'),
                                        tooltip:
                                            'Hear this word in ${card.languageCode}',
                                        color: cs.primary,
                                        icon: const Icon(
                                          Icons.volume_up_rounded,
                                          size: 26,
                                        ),
                                        onPressed: () => unawaited(
                                          widget.onSpeakWord!(
                                            card.category ==
                                                    SrsCardCategory.howToSay
                                                ? card.glossesJson
                                                : card.expression,
                                            card.languageCode,
                                          ),
                                        ),
                                      ),
                                    const SizedBox(height: 12),
                                    Container(
                                      height: 1,
                                      color: cs.outlineVariant,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      card.glossesJson,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontSize: 24,
                                        height: 1.5,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: cs.surfaceContainerLow,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.control,
                                        ),
                                      ),
                                      child: Text(
                                        '「${card.contextSentence}」',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 20,
                                          height: 1.4,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: _revealed
                    // The rating row has FOUR labels side by side. The generic
                    // 360 px button cap left each one too narrow and clipped
                    // "Again · 1d" to "Again …". Give the row the same 480 px
                    // bound as the card above and trim the per-button padding,
                    // so every label fits in full. Still bounded, not full width.
                    ? Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: SizedBox(
                            height: 44,
                            child: Row(
                              children: [
                                for (final r in SrsRating.values)
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      child: FilledButton(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: switch (r) {
                                            SrsRating.again => cs.error,
                                            SrsRating.hard =>
                                              (Theme.of(context)
                                                          .extension<
                                                            AppSemanticColors
                                                          >() ??
                                                      AppSemanticColors.light)
                                                  .warning,
                                            SrsRating.good => cs.secondary,
                                            SrsRating.easy => cs.primary,
                                          },
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              AppRadii.control,
                                            ),
                                          ),
                                        ),
                                        onPressed: () => _answer(r),
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            '${switch (r) {
                                              SrsRating.again => 'Again',
                                              SrsRating.hard => 'Hard',
                                              SrsRating.good => 'Good',
                                              SrsRating.easy => 'Easy',
                                            }} · ${_intervalLabel(previews[r]!)}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : WideAction(
                        height: 44,
                        child: FilledButton(
                          onPressed: _reveal,
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Reveal',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tappable deck word on a kanji card's back. It reports its own global
/// bounds so the shared word-lookup popup can anchor above/below it.
class _KanjiWordChip extends StatefulWidget {
  const _KanjiWordChip({super.key, required this.word, required this.onTap});

  final String word;
  final ValueChanged<Rect> onTap;

  @override
  State<_KanjiWordChip> createState() => _KanjiWordChipState();
}

class _KanjiWordChipState extends State<_KanjiWordChip> {
  final GlobalKey _boxKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(AppRadii.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.control),
        onTap: () {
          final box = _boxKey.currentContext?.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          widget.onTap(box.localToGlobal(Offset.zero) & box.size);
        },
        child: Container(
          key: _boxKey,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.control),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Text(
            widget.word,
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
