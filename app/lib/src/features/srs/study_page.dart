// Study page (Phase 12) — full-page Anki-like front → Reveal → Again/Hard/Good/Easy.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/app_toast.dart';
import '../../core/theme/app_theme.dart';

import 'card_editor_page.dart';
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
    this.onSpeakWord,
  });
  final SrsStore store;
  final SrsScheduler scheduler;

  /// When set, only cards with this stored language code are studied.
  final String? languageCode;

  /// A review-only category (e.g. "How to say" phrases). Cards in a category
  /// are never scheduled: they are shown front → Reveal → rating and removed
  /// from the queue like a normal review session.
  final SrsCardCategory? category;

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

  @override
  void initState() {
    super.initState();
    _buildQueue();
  }

  void _buildQueue() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (widget.category != null) {
      _queue = widget.store.cardsByCategory(widget.category!).toList();
      _queue.shuffle();
      _idx = 0;
      _revealed = false;
      _isReviewMode = true;
      return;
    }
    bool matches(SrsCard c) =>
        widget.languageCode == null || c.languageCode == widget.languageCode;
    final learn = widget.store.learnCards(limit: 200).where(matches).toList();
    final dueReview = widget.store
        .dueReviewCards(now, limit: 200)
        .where(matches)
        .toList();
    final news = widget.store.newCards(limit: 20).where(matches).toList();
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

  void _answer(SrsRating rating) {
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
                      onTap: _revealed
                          ? null
                          : () => setState(() {
                              _revealPressed = false;
                              _revealed = true;
                            }),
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
                                if (_revealed)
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
                          onPressed: () => setState(() => _revealed = true),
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
