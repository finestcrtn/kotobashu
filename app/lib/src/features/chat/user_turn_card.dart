import 'package:flutter/material.dart';

import '../../core/brain/output/json_reply.dart';

/// Splits [text] at the first occurrence of [mistake] so the UI can render
/// "before + struck mistake + replacement + after". Returns null when the
/// mistake is absent/empty — the caller then falls back to a plain bubble.
({String before, String mistake, String after})? findMistakeSpan(
  String text,
  String mistake,
) {
  final t = text.trim();
  final m = mistake.trim();
  if (m.isEmpty) return null;
  final idx = t.indexOf(m);
  if (idx < 0) return null;
  return (
    before: t.substring(0, idx),
    mistake: t.substring(idx, idx + m.length),
    after: t.substring(idx + m.length),
  );
}

/// Main-page block showing the user's last message (what the AI just replied
/// to). Data-driven: it only reads plain text + the optional `<json>` metadata
/// and is purely presentational:
///
/// - **Correction** (`has_correction:true` + a usable mistake): the bad part is
///   struck through (red) and the corrected phrase eases in beside it, with the
///   explanation in a small bubble below.
/// - **No correction, a normal conversation turn**: a soft "you're good"
///   confirmation (check pulse + tint) when the user made no mistake.
/// - **Info turn**: neutral — no correction markup, no "good" decorations.
/// - Missing/weird JSON always degrades to a plain bubble; nothing breaks.
class UserTurnCard extends StatefulWidget {
  const UserTurnCard({
    super.key,
    required this.text,
    this.structured,
  });

  final String text;
  final StructuredReply? structured;

  @override
  State<UserTurnCard> createState() => _UserTurnCardState();
}

enum _UserState { plain, corrected, good, info }

class _UserTurnCardState extends State<UserTurnCard>
    with TickerProviderStateMixin {
  late final AnimationController _anim;
  _UserState _state = _UserState.plain;
  ({String before, String mistake, String after})? _span;

  @override
  void initState() {
    super.initState();
    _state = _deriveState();
    _span = null;
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    if (_state == _UserState.corrected || _state == _UserState.good) {
      _anim.forward();
    }
  }

  _UserState _deriveState() {
    final s = widget.structured;
    if (s == null) return _UserState.plain;
    if (s.hasCorrection) return _UserState.corrected;
    return _UserState.good;
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.structured;
    switch (_state) {
      case _UserState.corrected:
        return _buildCorrected(context, s);
      case _UserState.good:
        return _buildGood(context);
      case _UserState.info:
        return _buildBubble(context);
      case _UserState.plain:
        return _buildBubble(context);
    }
  }

  /// Correction view: struck mistake + easing-in corrected phrase + optional
  /// explanation bubble.
  Widget _buildCorrected(BuildContext context, StructuredReply? s) {
    final cs = Theme.of(context).colorScheme;
    final text = widget.text;

    final span = _span;
    final Widget content;
    if (span == null) {
      content = Text(
        text,
        textAlign: TextAlign.center,
        style: _baseStyle(context),
      );
    } else {
      content = AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final t = Curves.easeOutCubic.transform(_anim.value);
          final mistakenFade = (1 - (t / 0.35).clamp(0.0, 1.0));
          final fixFade = ((t - 0.22) / 0.55).clamp(0.0, 1.0);
          return RichText(
            textAlign: TextAlign.center,
            text: TextSpan(
              style: _baseStyle(context),
              children: [
                TextSpan(text: span.before),
                if (span.mistake.isNotEmpty)
                  TextSpan(
                    text: span.mistake,
                    style: TextStyle(
                      color: Color.lerp(
                        Colors.white,
                        const Color(0xFFFFB4B4),
                        mistakenFade,
                      ),
                      decoration: TextDecoration.lineThrough,
                      decorationColor: const Color(0xFFFFB4B4),
                      decorationThickness: 2.5,
                    ),
                  ),
                TextSpan(
                  text: ' corrected',
                  style: TextStyle(
                    color: cs.onPrimary.withValues(alpha: 1),
                    fontWeight: FontWeight.w800,
                    backgroundColor: Colors.white.withValues(
                      alpha: 0.16 * fixFade,
                    ),
                  ),
                ),
                if (span.after.isNotEmpty)
                  TextSpan(
                    text: span.after.startsWith(' ') ? span.after : ' ${span.after}',
                  ),
              ],
            ),
          );
        },
      );
    }

    final explanationCard = null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildBubbleContent(content, cs),
      ],
    );
  }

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
                  color: Colors.white.withValues(alpha: t < 0.5 ? 1 : 0.9),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  widget.text,
                  textAlign: TextAlign.center,
                  style: _baseStyle(context),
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

  Widget _buildBubble(BuildContext context) {
    return _buildBubbleContent(
      Text(
        widget.text,
        textAlign: TextAlign.center,
        style: _baseStyle(context),
      ),
      Theme.of(context).colorScheme,
    );
  }

  /// The user bubble itself: tinted card, centered, fixed generous whitespace.
  Widget _buildBubbleContent(Widget child, ColorScheme cs, {bool glow = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      decoration: BoxDecoration(
        color: glow ? cs.primary : cs.primary.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: (glow ? cs.primary : Colors.black)
                .withValues(alpha: glow ? 0.25 : 0.08),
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
        color: Colors.white,
      );
}

/// Description bubble that scales + fades in once the correction animation has
/// mostly played out.
class _AnimatedExplanation extends StatelessWidget {
  const _AnimatedExplanation({required this.animation, required this.text});

  final Animation<double> animation;
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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
                children: [
                  Icon(Icons.lightbulb_outline_rounded, size: 16, color: cs.tertiary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        color: cs.onSurface,
                      ),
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