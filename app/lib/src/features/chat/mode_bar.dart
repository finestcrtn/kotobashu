import 'package:flutter/material.dart';

import '../../core/brain/mode.dart';

/// Compact top bar showing the ACTIVE conversation mode. Tap a segment to
/// switch modes instantly (the big speak button stays usable). Pass [modes] to
/// show a subset of modes (e.g. Free + Roleplay for the shipped build).
class ModeBar extends StatelessWidget {
  const ModeBar({
    super.key,
    required this.mode,
    required this.onMode,
    this.modes,
  });

  final ChatMode mode;
  final ValueChanged<ChatMode> onMode;

  /// Visible segments; defaults to all modes.
  final List<ChatMode>? modes;

  static const _labels = {
    ChatMode.free: 'Free',
    ChatMode.roleplay: 'Roleplay',
    ChatMode.learn: 'Learn',
  };

  static const _icons = {
    ChatMode.free: Icons.chat_bubble_outline_rounded,
    ChatMode.roleplay: Icons.theater_comedy_outlined,
    ChatMode.learn: Icons.school_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final visible = modes ?? ChatMode.values;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final m in visible) ...[
            if (m != visible.first) const SizedBox(width: 2),
            _segment(m, cs),
          ],
        ],
      ),
    );
  }

  Widget _segment(ChatMode m, ColorScheme cs) {
    final active = m == mode;
    return GestureDetector(
      onTap: () => onMode(m),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? cs.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _icons[m],
              size: 15,
              color: active ? cs.onPrimary : cs.outline,
            ),
            const SizedBox(width: 6),
            Text(
              _labels[m]!,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? cs.onPrimary : cs.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ],
        ),
      ),
    );
  }
}