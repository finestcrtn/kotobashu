import 'package:flutter/material.dart';

import '../../core/brain/correct_reply.dart';
import '../../core/theme/app_theme.dart';
import '../../core/text/diff_words.dart';
import '../lookup/lookup_engine.dart';
import '../lookup/word_resolver.dart';
import 'lookable_text.dart';

/// Git-style segments of a message's original → corrected text, for rendering.
extension UserCorrectionSegments on UserCorrection {
  List<DiffSeg> segments(String original) => diffWords(original, corrected);
}

/// Wrong-part highlight (struck through).
const kMistakeColor = AppColors.mistakeHighlight;

/// Injected-correction highlight.
const kFixColor = AppColors.fixHighlight;

/// Main-page block showing the user's last message (what the AI just replied
/// to). Data-driven and purely presentational:
///
/// - **Correction** (checked + mistakes + a usable diff): wrong parts are
///   struck through red, corrected parts ease in green beside them, with the
///   explanation in a small bubble below.
/// - **Good** (checked + clean): soft "you're good" confirmation (check pulse
///   + tint).
/// - **Explained** (checked, mistakes reported, but the model echoed the text
///   unchanged): plain bubble plus the explanation, so a finished check always
///   leaves visible feedback instead of a "Checked" chip over nothing.
/// - **Plain** (unchecked, skipped, or malformed result): neutral bubble —
///   deliberately NO tick. A tick without a real check is a lie, so the
///   absence of a correction result never decorates.
class UserTurnCard extends StatefulWidget {
  const UserTurnCard({
    super.key,
    required this.text,
    this.correction,
    this.lookupEngine,
    this.onLookup,
    this.onMissedTap,
    this.onLookupPending,
  });

  final String text;
  final UserCorrection? correction;

  /// When set, the user's text becomes tappable for word lookup — the same
  /// behaviour as the AI reply bubble, driven by the shared [LookableText].
  final WordResolver? lookupEngine;
  final void Function(
    LookupResult result,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookup;
  final VoidCallback? onMissedTap;
  final void Function(
    String word,
    Rect anchorGlobal,
    Offset tapGlobal,
    String bubbleText,
  )?
  onLookupPending;

  @override
  State<UserTurnCard> createState() => _UserTurnCardState();
}

enum _UserState { plain, corrected, good, explained }

class _UserTurnCardState extends State<UserTurnCard>
    with TickerProviderStateMixin {
  /// Keys the diff [RichText] in the corrected state so a tap can be mapped to
  /// the character under it (same mechanism as [LookableText]).
  final GlobalKey _diffKey = GlobalKey();

  late final AnimationController _anim;
  late _UserState _state;
  List<DiffSeg> _segs = const [];
  bool _lookupPressed = false;

  @override
  void initState() {
    super.initState();
    final derived = _deriveState();
    _state = derived.$1;
    _segs = derived.$2;
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    if (_state != _UserState.plain) _anim.forward();
  }

  /// A correction can land after this widget is already on screen: the auto
  /// check attaches it when the reply arrives, and the manual button attaches
  /// it later. The bubble keeps the same key, so Flutter reuses this State —
  /// deriving only in [initState] left the verdict invisible forever.
  @override
  void didUpdateWidget(covariant UserTurnCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.correction == widget.correction &&
        oldWidget.text == widget.text) {
      return;
    }
    final derived = _deriveState();
    setState(() {
      _state = derived.$1;
      _segs = derived.$2;
    });
    if (_state != _UserState.plain) {
      _anim.forward(from: 0);
    } else {
      _anim.reset();
    }
  }

  /// Returns the state plus the segments to render (non-empty only when the
  /// state is corrected with a usable diff). A verdict that reports mistakes
  /// but returns the text unchanged still shows its explanations — otherwise
  /// the "Checked" chip would sit over a plain bubble with no feedback.
  (_UserState, List<DiffSeg>) _deriveState() {
    final c = widget.correction;
    if (c == null) return (_UserState.plain, const []);
    if (!c.hasMistakes) return (_UserState.good, const []);
    final segs = c.segments(widget.text);
    if (hasCorrectionDiff(segs)) return (_UserState.corrected, segs);
    if (_clean(c.explanations).isNotEmpty) {
      return (_UserState.explained, const []);
    }
    return (_UserState.plain, const []);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    switch (_state) {
      case _UserState.corrected:
        return _buildCorrected(context);
      case _UserState.good:
        return _buildGood(context);
      case _UserState.explained:
        return _buildExplained(context);
      case _UserState.plain:
        return _buildBubble(context);
    }
  }

  /// Correction view: red-struck wrong parts + green easing-in fixes +
  /// explanation bubble (appears once the animation mostly played out).
  Widget _buildCorrected(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    final explanations = _clean(
      widget.correction?.explanations ?? const <String>[],
    );
    // The diff is built from segments of the SAME text, so concatenating them
    // reproduces exactly what RichText renders — the string the shared tap
    // resolver needs for its pixel → character mapping.
    final displayedText = _segs.map((s) => s.text).join();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildBubbleContent(
          SelectionArea(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown:
                  widget.lookupEngine == null ||
                      MediaQuery.of(context).disableAnimations
                  ? null
                  : (_) => setState(() => _lookupPressed = true),
              onTapCancel: () {
                if (_lookupPressed) setState(() => _lookupPressed = false);
              },
              onTapUp: widget.lookupEngine == null
                  ? null
                  : (d) {
                      if (_lookupPressed) {
                        setState(() => _lookupPressed = false);
                      }
                      _handleDiffTap(d.globalPosition, displayedText);
                    },
              child: AnimatedBuilder(
                animation: _anim,
                builder: (context, _) {
                  final t = Curves.easeOutCubic.transform(_anim.value);
                  final mistakenFade = (1 - (t / 0.35).clamp(0.0, 1.0));
                  final fixFade = ((t - 0.22) / 0.55).clamp(0.0, 1.0);
                  return AnimatedOpacity(
                    duration: AppMotion.durationFor(context, AppMotion.tap),
                    opacity: _lookupPressed ? 0.72 : 1,
                    child: RichText(
                      key: _diffKey,
                      textAlign: TextAlign.center,
                      text: TextSpan(
                        style: _baseStyle(context),
                        children: [
                          for (final s in _segs)
                            if (s.op == DiffOp.same)
                              TextSpan(text: s.text)
                            else if (s.op == DiffOp.del)
                              TextSpan(
                                text: s.text,
                                style: TextStyle(
                                  color: Color.lerp(
                                    cs.onPrimary,
                                    semanticColors.mistakeHighlight,
                                    mistakenFade,
                                  ),
                                  decoration: TextDecoration.lineThrough,
                                  decorationColor:
                                      semanticColors.mistakeHighlight,
                                  decorationThickness: 2.5,
                                ),
                              )
                            else
                              TextSpan(
                                text: s.text,
                                style: TextStyle(
                                  color: Color.lerp(
                                    cs.onPrimary,
                                    semanticColors.fixHighlight,
                                    fixFade,
                                  ),
                                  fontWeight: FontWeight.w800,
                                  backgroundColor: semanticColors.fixHighlight
                                      .withValues(alpha: 0.22 * fixFade),
                                ),
                              ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          cs,
        ),
        if (explanations.isNotEmpty)
          _AnimatedExplanation(animation: _anim, explanations: explanations),
      ],
    );
  }

  void _handleDiffTap(Offset globalPosition, String displayedText) {
    final engine = widget.lookupEngine;
    final onLookup = widget.onLookup;
    if (engine == null || onLookup == null) return;
    WordLookupTap.resolve(
      root: _diffKey.currentContext?.findRenderObject(),
      text: displayedText,
      globalPosition: globalPosition,
      resolver: engine,
      onLookup: onLookup,
      onMissedTap: widget.onMissedTap ?? () {},
      onLookupPending: widget.onLookupPending,
    );
  }

  /// Drops blank/whitespace-only entries so the bubble never shows an empty
  /// bullet, and trims each one.
  static List<String> _clean(List<String> raw) => [
    for (final e in raw)
      if (e.trim().isNotEmpty) e.trim(),
  ];

  Widget _buildGood(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _buildBubbleContent(
      AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final t = _anim.value;
          final pulse = 1.0 + 0.35 * (1 - (t * 2).clamp(0.0, 1.0));
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Transform.scale(
                scale: pulse,
                child: Icon(
                  Icons.check_circle_rounded,
                  size: 22,
                  color: cs.onPrimary.withValues(alpha: t < 0.5 ? 1 : 0.9),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: LookableText(
                  text: widget.text,
                  textAlign: TextAlign.center,
                  style: _baseStyle(context),
                  lookupEngine: widget.lookupEngine,
                  onLookup: widget.onLookup,
                  onMissedTap: widget.onMissedTap,
                  onLookupPending: widget.onLookupPending,
                ),
              ),
            ],
          );
        },
      ),
      cs,
      glow: true,
    );
  }

  /// The model claimed a mistake but sent the line back unchanged. There is
  /// no diff to draw, so show the note it wrote and the original text — a
  /// visible result for a finished check, with no invented red/green spans.
  Widget _buildExplained(BuildContext context) {
    final explanations = _clean(
      widget.correction?.explanations ?? const <String>[],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildBubble(context),
        if (explanations.isNotEmpty)
          _AnimatedExplanation(animation: _anim, explanations: explanations),
      ],
    );
  }

  Widget _buildBubble(BuildContext context) {
    return _buildBubbleContent(
      LookableText(
        text: widget.text,
        textAlign: TextAlign.center,
        style: _baseStyle(context),
        lookupEngine: widget.lookupEngine,
        onLookup: widget.onLookup,
        onMissedTap: widget.onMissedTap,
        onLookupPending: widget.onLookupPending,
      ),
      Theme.of(context).colorScheme,
    );
  }

  /// The user bubble itself: tinted card, centered, fixed generous whitespace.
  Widget _buildBubbleContent(
    Widget child,
    ColorScheme cs, {
    bool glow = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      decoration: BoxDecoration(
        color: glow ? cs.primary : cs.primary.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: (glow ? cs.primary : cs.shadow).withValues(
              alpha: glow ? 0.25 : 0.08,
            ),
            blurRadius: glow ? 18 : 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }

  TextStyle _baseStyle(BuildContext context) => TextStyle(
    fontSize: 17,
    height: 1.5,
    fontWeight: FontWeight.w600,
    color: Theme.of(context).colorScheme.onPrimary,
  );
}

/// Description bubble that scales + fades in once the correction animation has
/// mostly played out. ONE bullet per mistake, so a message with three errors
/// reads as three separate explanations rather than one run-on sentence.
class _AnimatedExplanation extends StatelessWidget {
  const _AnimatedExplanation({
    required this.animation,
    required this.explanations,
  });

  final Animation<double> animation;
  final List<String> explanations;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 13.5, height: 1.4, color: cs.onSurface);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final appear = (((animation.value - 0.55) / 0.45).clamp(0.0, 1.0));
        final opacity = Curves.easeOut.transform(appear);
        final slide = 10.0 * (1 - appear);
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, slide),
            child: Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.tertiaryContainer.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: cs.tertiary.withValues(alpha: 0.25)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.lightbulb_outline_rounded,
                      size: 16,
                      color: cs.tertiary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: explanations.length == 1
                        ? Text(explanations.first, style: style)
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final e in explanations)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '• ',
                                        style: style.copyWith(
                                          color: cs.tertiary,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Flexible(child: Text(e, style: style)),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
