import 'package:flutter/material.dart';

import '../../core/brain/mode.dart';

/// Session-start chooser: the three modes as plain tap buttons (no preselection
/// — none of them is "active"). Tapping one STARTS that mode; alternatively just
/// speak/type and the mode is decided by what you say (detectMode + the model).
class ModeChooser extends StatelessWidget {
  const ModeChooser({super.key, required this.onChoose});

  final ValueChanged<ChatMode> onChoose;

  static const _cards = [
    (
      ChatMode.roleplay,
      Icons.theater_comedy_outlined,
      'Roleplay',
      'Practice a scenario with a character — café, shopping, directions.',
    ),
    (
      ChatMode.learn,
      Icons.school_outlined,
      'Learn',
      'Study mode — drill your mistakes, grammar explanations, lessons.',
    ),
    (
      ChatMode.free,
      Icons.chat_bubble_outline_rounded,
      'Free chat',
      'Just talk — anything you want. Mistakes are tracked quietly.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Pick a mode to start — or just speak and let it decide',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Tap a card, or just say it — e.g. "ロールプレイしよう"',
          style: TextStyle(fontSize: 12.5, color: cs.outline),
        ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final (m, icon, title, subtitle) in _cards)
              _ModeCard(
                mode: m,
                icon: icon,
                title: title,
                subtitle: subtitle,
                onTap: () => onChoose(m),
              ),
          ],
        ),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.mode,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final ChatMode mode;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 240,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: cs.outline.withValues(alpha: 0.25)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 22, color: cs.primary),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: cs.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
      ),
    );
  }
}