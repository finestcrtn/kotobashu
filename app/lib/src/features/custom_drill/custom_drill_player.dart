// Duolingo-style drill player: progress bar, mixed exercise cards, instant
// green/red feedback with animated banners, and a celebratory finish screen.
library;

import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'custom_drill_engine.dart';

class CustomDrillPlayer extends StatefulWidget {
  const CustomDrillPlayer({
    super.key,
    required this.session,
    required this.onExit,
    this.random,
  });

  final DrillSession session;
  final VoidCallback onExit;

  /// Test seam for match-pair tile order.
  final Random? random;

  @override
  State<CustomDrillPlayer> createState() => _CustomDrillPlayerState();
}

class _CustomDrillPlayerState extends State<CustomDrillPlayer> {
  int _index = 0;
  bool? _correct;
  String? _correction;
  int _correctCount = 0;
  bool _finished = false;

  List<DrillExercise> get _exercises => widget.session.exercises;

  void _onChecked(bool correct, {String? correction}) {
    if (!mounted || _correct != null) return;
    setState(() {
      _correct = correct;
      _correction = correction;
      if (correct) _correctCount++;
    });
  }

  void _continue() {
    if (_index + 1 >= _exercises.length) {
      setState(() => _finished = true);
      return;
    }
    setState(() {
      _index++;
      _correct = null;
      _correction = null;
    });
  }

  void _restart() {
    setState(() {
      _index = 0;
      _correct = null;
      _correction = null;
      _correctCount = 0;
      _finished = false;
    });
  }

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
    if (_finished) return _buildFinished(context, cs);
    final exercise = _exercises[_index];
    final fraction = (_index + (_correct != null ? 1 : 0)) / _exercises.length;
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
                  '${_index + 1} / ${_exercises.length}',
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
                      child: _buildExercise(context, exercise),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_correct != null) _buildFeedback(context, cs),
        ],
      ),
    );
  }

  Widget _buildExercise(BuildContext context, DrillExercise exercise) {
    return switch (exercise) {
      MatchPairsExercise e => _MatchPairsView(
        key: ValueKey('match-${e.hashCode}-$_index'),
        exercise: e,
        onChecked: _onChecked,
        random: widget.random,
      ),
      WordOrderExercise e => _WordOrderView(
        key: ValueKey('order-${e.hashCode}-$_index'),
        exercise: e,
        onChecked: _onChecked,
      ),
      MultipleChoiceExercise e => _MultipleChoiceView(
        key: ValueKey('mc-${e.hashCode}-$_index'),
        exercise: e,
        onChecked: _onChecked,
      ),
      ClozeExercise e => _ClozeView(
        key: ValueKey('cloze-${e.hashCode}-$_index'),
        exercise: e,
        onChecked: _onChecked,
      ),
    };
  }

  Widget _buildFeedback(BuildContext context, ColorScheme cs) {
    final ok = _correct ?? false;
    final accent = ok ? _successColor(context) : cs.error;
    final foreground = _onAccent(accent);
    final isLast = _index + 1 >= _exercises.length;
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
                          if (_correction != null &&
                              _correction!.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                _correction!,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.3,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                        ],
                      ),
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
    final total = _exercises.length;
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
                const SizedBox(height: 28),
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

// --------------------------------------------------------------- Word order

class _WordOrderView extends StatefulWidget {
  const _WordOrderView({
    super.key,
    required this.exercise,
    required this.onChecked,
  });
  final WordOrderExercise exercise;
  final void Function(bool correct, {String? correction}) onChecked;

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
    widget.onChecked(same, correction: same ? null : widget.exercise.target);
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
        const _PromptTitle('Translate this sentence'),
        _PromptCard(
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
    required this.onChecked,
  });
  final MultipleChoiceExercise exercise;
  final void Function(bool correct, {String? correction}) onChecked;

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
          child: Center(
            child: Text(
              exercise.prompt,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: exercise.isSentence ? 23 : 34,
                fontWeight: FontWeight.w800,
                height: 1.3,
                color: cs.onSurface,
              ),
            ),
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

enum _OptionState { idle, correct, wrong, dimmed }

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
      _OptionState.dimmed => cs.surfaceContainerLow.withValues(alpha: 0.6),
      _OptionState.idle => cs.surface,
    };
    final border = switch (state) {
      _OptionState.correct => success,
      _OptionState.wrong => cs.error,
      _ => cs.outlineVariant,
    };
    final fg = switch (state) {
      _OptionState.correct => success,
      _OptionState.wrong => cs.error,
      _OptionState.dimmed => cs.onSurfaceVariant,
      _OptionState.idle => cs.onSurface,
    };
    final trailing = switch (state) {
      _OptionState.correct => Icon(Icons.check_circle_rounded, color: success),
      _OptionState.wrong => Icon(Icons.cancel_rounded, color: cs.error),
      _ => null,
    };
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
                  if (trailing != null) ...[trailing],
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
    required this.onChecked,
  });
  final ClozeExercise exercise;
  final void Function(bool correct, {String? correction}) onChecked;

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
                spacing: isJa ? 0 : 6,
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
                      Text(
                        exercise.tokens[i],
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
    required this.onChecked,
    this.random,
  });
  final MatchPairsExercise exercise;
  final void Function(bool correct, {String? correction}) onChecked;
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          constraints: const BoxConstraints(minHeight: 64),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadii.control),
            border: Border.all(color: border, width: 1.6),
          ),
          child: Center(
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
        ),
      ),
    );
  }
}
