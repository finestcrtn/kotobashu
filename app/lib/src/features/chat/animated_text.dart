import 'dart:async';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'reveal_planner.dart';

class AnimatedText extends StatefulWidget {
  const AnimatedText({
    super.key,
    required this.text,
    this.duration,
    this.progress,
    this.revealedChars = -1,
    this.isAnimating = false,
    this.style,
    this.onTap,
  });

  final String text;

  /// Audio duration — used as a fallback timet when [progress] is not
  /// available (e.g. playback position reporting is disabled).
  final Duration? duration;

  /// Live 0..1 playback progress of the actual audio. When provided, text
  /// reveal is driven by this instead of a timer, so it stays locked to
  /// what is genuinely being heard.
  final ValueListenable<double>? progress;

  /// Monotonic count of front characters revealed so far (driven at a constant
  /// rate by the caller). When >= 0 this takes priority over [progress]: the
  /// text is shown up to that many characters (snapped to whole words), so a
  /// streamed reply reveals word-by-word as its audio plays instead of
  /// appending the whole block.
  final int revealedChars;

  final bool isAnimating;
  final TextStyle? style;
  final VoidCallback? onTap;

  @override
  State<AnimatedText> createState() => _AnimatedTextState();
}

class _AnimatedTextState extends State<AnimatedText> {
  TextRevealPlanner? _planner;
  int _visibleTokens = 0;
  bool _animationDone = true;
  Timer? _timer;
  int _timerWeight = 0;
  VoidCallback? _progressListener;
  String _lastText = '';

  @override
  void initState() {
    super.initState();
    _resetForText(widget.text);
    _subscribeProgress();
  }

  @override
  void didUpdateWidget(AnimatedText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _resetForText(widget.text);
    }
    if (old.progress != widget.progress) {
      _subscribeProgress();
      _startIfNeeded();
    }
    if (old.isAnimating != widget.isAnimating) {
      _startIfNeeded();
    }
  }

  @override
  void dispose() {
    _unsubscribeProgress();
    _timer?.cancel();
    super.dispose();
  }

  void _resetForText(String text) {
    // Streamed replies grow the text as a pure prefix. When that happens, keep
    // the already-revealed tokens instead of replanning/resetting, so the
    // karaoke reveal never rewinds or flashes.
    final prefixGrowth = _lastText.isNotEmpty && text.startsWith(_lastText);
    _lastText = text;
    _planner = TextRevealPlanner(text);
    _timer?.cancel();
    if (prefixGrowth) {
      _visibleTokens = _visibleTokens.clamp(0, _planner!.tokens.length);
      return;
    }
    // Fresh (non-prefix) text: start the reveal at the current audio progress.
    final progress = widget.progress?.value ?? 0.0;
    _visibleTokens = widget.isAnimating
        ? _planner!.tokenCountForProgress(progress)
        : (_planner!.tokens.length);
    _animationDone = !widget.isAnimating;
  }

  void _subscribeProgress() {
    _unsubscribeProgress();
    final progress = widget.progress;
    if (progress == null) return;
    _progressListener = () => _onProgressChanged(progress.value);
    progress.addListener(_progressListener!);
    // Pick up the current value immediately in case playback already
    // reported progress before we mounted.
    _onProgressChanged(progress.value);
  }

  void _unsubscribeProgress() {
    final listener = _progressListener;
    if (listener != null) {
      widget.progress?.removeListener(listener);
      _progressListener = null;
    }
  }

  /// Keeps the first [count] characters of [text] (progressive, so the reveal
  /// flows at a steady pace — words fill continuously instead of freezing until
  /// a word boundary passes).
  static String _cutToWords(String text, int count) {
    if (count >= text.length) return text;
    final end = count < 0 ? 0 : count.clamp(0, text.length);
    return text.substring(0, end);
  }

  void _startIfNeeded() {
    _timer?.cancel();
    final planner = _planner;
    if (planner == null) return;

    if (!widget.isAnimating) {
      setState(() {
        _visibleTokens = planner.tokens.length;
        _animationDone = true;
      });
      return;
    }

    setState(() {
      _visibleTokens = 0;
      _animationDone = false;
    });

    // Prefer progress-driven reveal; fall back to a duration-based timer.
    if (widget.progress != null) return;

    final duration = widget.duration;
    if (duration == null || planner.totalWeight == 0 || planner.tokens.isEmpty) {
      setState(() {
        _visibleTokens = planner.tokens.length;
        _animationDone = true;
      });
      return;
    }

    _timerWeight = 0;
    final microsPerUnit =
        duration.inMicroseconds ~/ planner.totalWeight;
    if (microsPerUnit <= 0) {
      setState(() {
        _visibleTokens = planner.tokens.length;
        _animationDone = true;
      });
      return;
    }

    _timer = Timer.periodic(Duration(microseconds: microsPerUnit), (t) {
      _timerWeight++;
      final count = planner.tokenCountForProgress(
          _timerWeight / planner.totalWeight);
      setState(() => _visibleTokens = count);
      if (count >= planner.tokens.length) {
        t.cancel();
        setState(() => _animationDone = true);
      }
    });
  }

  void _onProgressChanged(double progressValue) {
    final planner = _planner;
    if (planner == null || !mounted) return;
    setState(() {
      // Never rewind the reveal, even if the audio-position/total ratio dips
      // mid-playback as the streamed reply grows.
      final target = planner.tokenCountForProgress(progressValue);
      if (target > _visibleTokens) _visibleTokens = target;
      if (progressValue >= 1.0) {
        _animationDone = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    // Word-by-word reveal driven by a monotonic char counter (streaming).
    if (widget.revealedChars >= 0) {
      final showAll = !widget.isAnimating;
      final visible = showAll ? widget.text : _cutToWords(widget.text, widget.revealedChars);
      if (visible.isEmpty) return const SizedBox.shrink();
      return GestureDetector(
        onTap: widget.onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final baseStyle =
                widget.style ??
                Theme.of(context).textTheme.headlineSmall?.copyWith(
                      height: 1.6,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface,
                    ) ??
                const TextStyle(height: 1.6, fontWeight: FontWeight.w500);
            final fontSize = _fitFontSize(context, widget.text, baseStyle, constraints);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.topCenter,
                child: Text(
                  visible,
                  style: baseStyle.copyWith(fontSize: fontSize),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          },
        ),
      );
    }

    final planner = _planner;
    if (planner == null || planner.tokens.isEmpty) {
      return const SizedBox.shrink();
    }

    final showAll = !widget.isAnimating || _animationDone;
    final displayText =
        showAll ? planner.revealText(planner.tokens.length) : planner.revealText(_visibleTokens);
    if (displayText.isEmpty) return const SizedBox.shrink();

    return GestureDetector(
      onTap: widget.onTap,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final baseStyle =
              widget.style ??
              Theme.of(context).textTheme.headlineSmall?.copyWith(
                    height: 1.6,
                    fontWeight: FontWeight.w500,
                    color: cs.onSurface,
                  ) ??
              const TextStyle(
                height: 1.6,
                fontWeight: FontWeight.w500,
              );
          final fontSize = _fitFontSize(context, widget.text, baseStyle, constraints);
          final scaledStyle = baseStyle.copyWith(fontSize: fontSize);

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Align(
              alignment: Alignment.topCenter,
              child: Text(
                displayText,
                style: scaledStyle,
                textAlign: TextAlign.center,
              ),
            ),
          );
        },
      ),
    );
  }

  /// Computes the largest font size whose full text lays out inside the
  /// available width/height. Scales down when the text does not fit, but
  /// never below [minScale] so the letters stay legible (close to the
  /// karaoke reveal size).
  double _fitFontSize(
    BuildContext context,
    String fullText,
    TextStyle baseStyle,
    BoxConstraints constraints,
  ) {
    final baseFont = baseStyle.fontSize ?? 24.0;
    if (fullText.isEmpty) return baseFont;

    final textWidth = (constraints.maxWidth - 40).clamp(60.0, double.infinity);
    final textBudget = constraints.maxHeight;

    final textScaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(
      text: TextSpan(text: fullText, style: baseStyle),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: null,
      textScaler: textScaler,
    )..layout(maxWidth: textWidth);

    const minScale = 0.5;
    var scale = painter.height > textBudget ? textBudget / painter.height : 1.0;
    scale = scale.clamp(minScale, 1.0);
    return baseFont * scale;
  }
}