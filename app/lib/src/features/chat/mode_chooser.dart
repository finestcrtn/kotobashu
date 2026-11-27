import 'package:flutter/material.dart';

import '../../core/brain/mode.dart';
import '../../core/theme/app_theme.dart';

/// One card in the start menu: the mode it starts, and how it looks.
class StartOption {
  const StartOption({
    required this.mode,
    required this.icon,
    required this.title,
    required this.description,
  });

  final ChatMode mode;
  final IconData icon;
  final String title;
  final String description;
}

/// The cards offered when starting a chat.
///
/// A LIST, not a fixed pair: adding a mode later (e.g. a random-topic mode that
/// has the app open a topic by itself) is one entry here and nothing else.
///
/// There is deliberately **no preselected state** — none of these is "active";
/// a mode is simply how a chat was started, and nothing switches a chat between
/// modes afterwards. That is why this menu only ever appears when a chat is
/// about to be created.
const List<StartOption> kStartOptions = [
  StartOption(
    mode: ChatMode.free,
    icon: Icons.chat_bubble_outline_rounded,
    title: 'Free chat',
    description:
        'Start an empty conversation. Say or type whatever you like and the '
        'app answers you.',
  ),
  StartOption(
    mode: ChatMode.roleplay,
    icon: Icons.theater_comedy_outlined,
    title: 'Roleplay',
    description:
        'The app sets the scene — café, concert, directions. Approve the '
        'scenario it suggests or bring your own, then act it out.',
  ),
  StartOption(
    mode: ChatMode.topic,
    icon: Icons.casino_outlined,
    title: 'Random topic',
    description:
        'The app asks you one open question out of the blue — movies, food, '
        'your week. You answer and the conversation takes off from there.',
  ),
];

/// Start menu: one big card per [kStartOptions] entry, each with an icon, a
/// title and a description. Tapping a card reports that mode; nothing is
/// preselected.
///
/// Used in two places, deliberately: as the whole main page when there are no
/// chats at all (first launch, or after "Reset everything"), and inside a
/// centred overlay when "New chat" is tapped in a live session. Same widget,
/// same options, same callback.
class ModeChooser extends StatelessWidget {
  const ModeChooser({super.key, required this.onChoose, this.options});

  final ValueChanged<ChatMode> onChoose;

  /// Defaults to [kStartOptions]; overridable in tests.
  final List<StartOption>? options;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = options ?? kStartOptions;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'How do you want to start?',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 16),
        // A column, not a wrap: one card per row, so a third or fourth option
        // reads as a longer list rather than a shrinking grid.
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _StartCard(option: items[i], onTap: () => onChoose(items[i].mode)),
        ],
      ],
    );
  }
}

class _StartCard extends StatelessWidget {
  const _StartCard({required this.option, required this.onTap});

  final StartOption option;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${option.title}. ${option.description}',
      child: Material(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.card),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.card),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadii.compact),
                  ),
                  child: Icon(option.icon, size: 20, color: cs.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        option.title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        option.description,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.3,
                          color: cs.onSurface.withValues(alpha: 0.65),
                        ),
                      ),
                    ],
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

/// The centred overlay "New chat" opens. Returns the chosen mode, or null if
/// the user dismissed it without picking — in which case the current chat is
/// left exactly as it was.
Future<ChatMode?> showModeChooser(BuildContext context) {
  return showGeneralDialog<ChatMode>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cancel',
    barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.4),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, _) => Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Material(
            type: MaterialType.transparency,
            child: ModeChooser(onChoose: (m) => Navigator.of(ctx).pop(m)),
          ),
        ),
      ),
    ),
  );
}
