import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Bounds for the explanation body. A breakdown is never allowed to push the
/// reply off screen: the card grows up to [maxBodyHeight] and then scrolls.
const double kExplainMaxBodyHeight = 220;
const double kExplainMinBodyHeight = 56;

/// The result bubble for the Explain tool.
///
/// By default there are only two states: visible with the breakdown, or
/// completely gone ("minimized" takes no space; the Explain chip is the only
/// way back). With [collapseToHeader] the card collapses to its header instead
/// and the header chevron expands it again.
///
/// The body is selectable (copy/paste) and scrollable: it scrolls inside the
/// card instead of overflowing the window, with a visible scrollbar.
class ExplainBubble extends StatefulWidget {
  const ExplainBubble({
    super.key,
    required this.text,
    required this.minimized,
    required this.onToggleMinimize,
    this.collapseToHeader = false,
    this.maxBodyHeight = kExplainMaxBodyHeight,
    this.showHeaderToggle = true,
  });

  /// The breakdown text.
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

  /// Whether the header chevron that minimizes/expands the bubble is shown.
  /// Hosts that own the toggle (TextTutor's Explain tool button) set this false.
  final bool showHeaderToggle;

  @override
  State<ExplainBubble> createState() => _ExplainBubbleState();
}

class _ExplainBubbleState extends State<ExplainBubble> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    final accent = semanticColors.hint;
    final minimized = widget.minimized;
    return AnimatedSize(
      duration: AppMotion.durationFor(context, AppMotion.standard),
      curve: AppMotion.standardCurve,
      alignment: Alignment.topCenter,
      // A zero-height child is a fully hidden bubble. AnimatedSize collapses to
      // it smoothly, then the parent has nothing left in layout. With
      // [collapseToHeader] the card stays as a compact header instead, and the
      // chevron toggles back to expanded.
      child: minimized && !widget.collapseToHeader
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
                      if (widget.showHeaderToggle)
                        IconButton(
                          onPressed: widget.onToggleMinimize,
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
                    // SCROLLABLE + BOUNDED + SELECTABLE. A long breakdown
                    // scrolls inside the card instead of overflowing, and its
                    // text can be selected and copied like the chunk bubble.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: kExplainMinBodyHeight,
                        maxHeight: widget.maxBodyHeight,
                      ),
                      child: Scrollbar(
                        controller: _controller,
                        thumbVisibility: true,
                        child: SingleChildScrollView(
                          controller: _controller,
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                          child: SelectionArea(
                            child: Text(
                              widget.text,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(color: cs.onSurface, height: 1.45),
                            ),
                          ),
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
