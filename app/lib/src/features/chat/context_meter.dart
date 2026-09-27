// TEMPORARY observation widget — the context meter.
//
// Purpose: while the new 8k + auto-compaction behaviour is being evaluated, show
// how full the current session's context is, how many tokens that is, and how
// far it is from the point where compaction fires. Bottom-right corner, always
// visible, touch-transparent.
//
// TO REMOVE BEFORE SHIPPING: flip [kShowContextMeter] to false. That is the
// whole removal — the call site in chat_page is already guarded by it, so the
// widget stops rendering and this file plus its import can be deleted.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/brain/context_budget.dart';

/// Kill-switch for the temporary meter. Set false to hide it everywhere.
const bool kShowContextMeter = true;

class ContextMeter extends StatelessWidget {
  const ContextMeter({super.key, required this.usage});

  final ContextUsage usage;

  /// Green while there is room, amber as the budget is approached, red once the
  /// next request would be compacted.
  Color _accent(BuildContext context) {
    final ratio = usage.budgetRatio;
    if (ratio >= 1) return const Color(0xFFE53935); // will compact now
    if (ratio >= 0.75) return const Color(0xFFF57C00); // close
    return const Color(0xFF2E7D32); // comfortable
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
          color: Colors.white.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.5)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('CONTEXT $pct%', style: style),
            Text('${usage.totalTokens} / ${usage.limit} tok', style: dim),
            Text('${usage.messageCount} msgs'
                '${usage.fixedTokens > 0 ? ' · ${usage.fixedTokens} fixed' : ''}',
                style: dim),
            Text('compacts at ${usage.budget} ($budgetPct%)',
                style: dim.copyWith(color: accent.withValues(alpha: 0.85))),
            if (usage.willCompact)
              Text('⚠ WILL COMPACT NEXT TURN',
                  style: style.copyWith(fontSize: 9.5)),
          ],
        ),
      ),
    );
  }
}
