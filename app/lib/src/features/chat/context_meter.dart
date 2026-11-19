// Retired debug-only context meter. It is deliberately not mounted by any
// product screen; the standalone widget remains for its focused tests only.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/brain/context_budget.dart';
import '../../core/theme/app_theme.dart';

/// Retired debug overlay. Keep the old widget available to its focused tests,
/// but never render it in the product UI.
const bool kShowContextMeter = false;

class ContextMeter extends StatelessWidget {
  const ContextMeter({super.key, required this.usage});

  final ContextUsage usage;

  /// Green while there is room, amber as the budget is approached, red once the
  /// next request would be compacted.
  Color _accent(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final semantics =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    final ratio = usage.budgetRatio;
    if (ratio >= 1) return cs.error; // will compact now
    if (ratio >= 0.75) return semantics.warning; // close
    return cs.secondary; // comfortable
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = _accent(context);
    final pct = math.min(999, (usage.windowRatio * 100).round());
    final budgetPct = math.min(999, (usage.budgetRatio * 100).round());
    final style = TextStyle(
      fontSize: 10.5,
      height: 1.25,
      fontWeight: FontWeight.w700,
      color: accent,
    );
    final dim = TextStyle(
      fontSize: 9.5,
      height: 1.25,
      color: cs.onSurfaceVariant,
    );

    return IgnorePointer(
      child: Container(
        key: const ValueKey('context-meter'),
        margin: const EdgeInsets.only(right: 6, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.5)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('CONTEXT $pct%', style: style),
            Text('${usage.totalTokens} / ${usage.limit} tok', style: dim),
            Text(
              '${usage.messageCount} msgs'
              '${usage.fixedTokens > 0 ? ' · ${usage.fixedTokens} fixed' : ''}',
              style: dim,
            ),
            Text(
              'compacts at ${usage.budget} ($budgetPct%)',
              style: dim.copyWith(color: accent.withValues(alpha: 0.85)),
            ),
            if (usage.willCompact)
              Text(
                '⚠ WILL COMPACT NEXT TURN',
                style: style.copyWith(fontSize: 9.5),
              ),
          ],
        ),
      ),
    );
  }
}
