import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Bounds for the explanation body. A breakdown is never allowed to push the
/// reply off screen: the card grows up to [maxBodyHeight] and then scrolls.
const double kExplainMaxBodyHeight = 220;
const double kExplainMinBodyHeight = 56;

/// The result bubble for the Explain tool.
///
/// There are only two states: visible with the breakdown, or completely gone.
/// "Minimized" means the bubble takes no space at all — the UI is exactly as if
/// Explain had never been tapped. The result stays cached in the page, so
/// showing it again is instant and never regenerates the LLM call. The header's
/// collapse icon and the Explain chip both hide it; only the chip brings it back.
///
/// No "add to deck" action: this is a grammar breakdown, not a dictionary
/// definition. Shared by the main reply card and the full-session history so
/// the two places a user can open an explanation behave identically.
class ExplainBubble extends StatelessWidget {
  const ExplainBubble({
    super.key,
    required this.text,
    required this.minimized,
    required this.onToggleMinimize,
    this.collapseToHeader = false,
    this.maxBodyHeight = kExplainMaxBodyHeight,
  });

  /// The breakdown text, already cleaned and size-capped by `explain_reply`.
  final String text;

  /// When true the bubble is collapsed. By default it is fully hidden; with
  /// [collapseToHeader] its header stays visible with an expand button.
  final bool minimized;

  /// Hides/shows the bubble.
  final VoidCallback onToggleMinimize;

  /// Keep the header visible while minimized so clicking its chevron again
  /// expands the bubble. Off by default so the main chat keeps its original
  /// "fully gone" behaviour.
  final bool collapseToHeader;

  /// Height cap for the scrollable breakdown body.
  final double maxBodyHeight;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    final accent = semanticColors.hint;
    return AnimatedSize(
      duration: AppMotion.durationFor(context, AppMotion.standard),
      curve: AppMotion.standardCurve,
      alignment: Alignment.topCenter,
      // A zero-height child is a fully hidden bubble. AnimatedSize collapses to
      // it smoothly, then the parent has nothing left in layout. With
      // [collapseToHeader] the card stays as a compact header instead, and the
      // chevron toggles back to expanded.
      child: minimized && !collapseToHeader
          ? const SizedBox(width: double.infinity, height: 0)
          : Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 8),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: semanticColors.hintContainer,
                borderRadius: BorderRadius.circular(AppRadii.card),
                border: Border.all(color: accent.withValues(alpha: 0.32)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const SizedBox(width: 12),
                      Icon(Icons.lightbulb_outlined, size: 16, color: accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: Text(
                            'Explanation',
                            style: TextStyle(
                              color: accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: onToggleMinimize,
                        tooltip: minimized
                            ? 'Show explanation'
                            : 'Hide explanation',
                        icon: Icon(
                          minimized ? Icons.expand_more : Icons.expand_less,
                          size: 18,
                          color: accent,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                  if (!minimized) ...[
                    Divider(height: 1, color: accent.withValues(alpha: 0.2)),
                    // SCROLLABLE + BOUNDED. A long or model-runaway breakdown
                    // scrolls inside the card instead of overflowing the window.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: kExplainMinBodyHeight,
                        maxHeight: maxBodyHeight,
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                        child: Text(
                          text,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: cs.onSurface, height: 1.45),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
