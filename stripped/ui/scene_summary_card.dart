import 'package:flutter/material.dart';

import '../../core/brain/compaction/scene_reviewer.dart';

/// Main-page card shown after a scene ends ("autopsy"): the spoken wrap-up as
/// a headline, the real mistakes as a rich "you said → say this" block, the
/// strengths, and an offer to practice the proposed next scene.
///
/// Purely presentational over a [SceneReport] + two callbacks:
/// [onPractice] (accept the proposal) and [onDismiss] (decline / close). It
/// never touches the brain, TTS or STT; a missing report simply shows nothing.
class SceneSummaryCard extends StatefulWidget {
  const SceneSummaryCard({
    super.key,
    required this.report,
    this.onPractice,
    this.onDismiss,
    this.onDrill,
  });

  final SceneReport report;
  final VoidCallback? onPractice;
  final VoidCallback? onDismiss;

  /// "Drill these mistakes" — switches into learn mode for the banked errors.
  final VoidCallback? onDrill;

  @override
  State<SceneSummaryCard> createState() => _SceneSummaryCardState();
}

class _SceneSummaryCardState extends State<SceneSummaryCard>
    with TickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final report = widget.report;

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final appear = Curves.easeOutCubic.transform(_ctrl.value);
        final errorsIn = ((_ctrl.value - 0.25) / 0.75).clamp(0.0, 1.0);
        final strengthsIn = ((_ctrl.value - 0.5) / 0.5).clamp(0.0, 1.0);

        return FadeTransition(
          opacity: CurvedAnimation(parent: _ctrl, curve: Curves.easeIn),
          child: Transform.translate(
            offset: Offset(0, 30 * (1 - appear)),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 560),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: cs.primary.withValues(alpha: 0.18)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 20,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHeader(cs),
                  const SizedBox(height: 8),
                  _buildErrors(cs, errorsIn),
                  if (report.strengths.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    _buildStrengths(cs, strengthsIn),
                  ],
                  const SizedBox(height: 8),
                  _buildActions(cs),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(ColorScheme cs) {
    final wrap = widget.report.spokenWrap.trim();
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.auto_awesome_rounded, size: 18, color: cs.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Session review',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                  color: cs.primary.withValues(alpha: 0.8),
                ),
              ),
              if (wrap.isNotEmpty)
                Text(
                  wrap,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF2D3748),
                    height: 1.35,
                  ),
                ),
            ],
          ),
        ),
        if (widget.onDismiss != null)
          InkWell(
            onTap: widget.onDismiss,
            borderRadius: BorderRadius.circular(100),
            child: SizedBox(
              width: 30,
              height: 30,
              child: Icon(Icons.close_rounded, size: 20, color: cs.outline),
            ),
          ),
      ],
    );
  }

  Widget _buildErrors(ColorScheme cs, double inProgress) {
    final errors = widget.report.errors;
    if (errors.isEmpty) {
      // Clean run: acknowledge it with a soft positive badge.
      return Opacity(
        opacity: inProgress,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF10B981).withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const Icon(Icons.verified_rounded, size: 18, color: Color(0xFF10B981)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'No real mistakes this time — nice work!',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Opacity(
      opacity: inProgress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Things to polish',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: cs.onSurface.withValues(alpha: 0.8),
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < errors.length; i++)
            _ErrorRow(
              error: errors[i],
              curve: CurvedAnimation(
                parent: _ctrl,
                curve: Interval(
                  0.25 + i * 0.1,
                  (0.25 + i * 0.1 + 0.5).clamp(0.0, 1.0),
                  curve: Curves.easeOutCubic,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStrengths(ColorScheme cs, double inProgress) {
    return Opacity(
      opacity: inProgress,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final s in widget.report.strengths)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(100),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.thumb_up_alt_rounded, size: 13, color: Color(0xFF10B981)),
                  const SizedBox(width: 5),
                  Text(
                    s,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActions(ColorScheme cs) {
    final nextScene = widget.report.nextScene;
    final hasDrill = widget.report.errors.isNotEmpty && widget.onDrill != null;
    final children = <Widget>[
      const Divider(height: 18, thickness: 0.5),
    ];
    if (nextScene != null && widget.onPractice != null) {
      children.addAll([
        Text(
          'Next up: $nextScene',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: cs.onSurface.withValues(alpha: 0.85),
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: widget.onPractice,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Practice'),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: widget.onDismiss,
              child: const Text('Not now'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (hasDrill) ...[
          FilledButton.tonalIcon(
            onPressed: widget.onDrill,
            icon: const Icon(Icons.school_outlined, size: 18),
            label: const Text('Drill these mistakes'),
          ),
        ],
      ]);
    } else {
      children.addAll([
        OutlinedButton.icon(
          onPressed: widget.onDismiss,
          icon: const Icon(Icons.arrow_forward_rounded, size: 16),
          label: const Text('Continue talking'),
        ),
        if (hasDrill) ...[
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: widget.onDrill,
            icon: const Icon(Icons.school_outlined, size: 18),
            label: const Text('Drill these mistakes'),
          ),
        ],
      ]);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

class _ErrorRow extends StatelessWidget {
  const _ErrorRow({required this.error, required this.curve});

  final SceneError error;
  final Animation<double> curve;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FadeTransition(
        opacity: curve,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.25),
            end: Offset.zero,
          ).animate(curve),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: cs.errorContainer.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RichText(
                  text: TextSpan(
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      color: cs.onSurface,
                    ),
                    children: [
                      TextSpan(
                        text: error.said,
                        style: const TextStyle(
                          color: Color(0xFFB91C1C),
                          decoration: TextDecoration.lineThrough,
                          decorationThickness: 2,
                        ),
                      ),
                      const TextSpan(text: '  →  '),
                      TextSpan(
                        text: error.shouldSay,
                        style: TextStyle(
                          color: cs.primary,
                          fontWeight: FontWeight.w800,
                          backgroundColor: cs.primary.withValues(alpha: 0.08),
                        ),
                      ),
                    ],
                  ),
                ),
                if (error.why.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      error.why,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: cs.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                if (error.topic != null && error.topic!.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surface,
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(color: cs.outline.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        error.topic!,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: cs.outline,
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