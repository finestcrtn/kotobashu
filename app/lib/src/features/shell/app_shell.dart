// The global sub-app switcher. Two floating buttons sit above everything at the
// top centre of the app; tapping one switches the WHOLE app mode between the
// main speaking partner (Chat) and the content-learning mini app (TextTutor).
// Both pages stay mounted in an IndexedStack so switching never reboots the
// chat, kills the local engine, or loses an in-flight session.
library;

import 'package:flutter/material.dart';

import '../../core/speech/speech_service.dart';
import '../../core/brain/llm_client.dart';
import '../../core/storage/app_paths.dart';
import '../chat/chat_page.dart';
import '../text_tutor/text_tutor_page.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.storageRoot,
    this.paths,
    this.settingsEpoch,
    this.initialTab = 0,
    this.chatBootLlm = true,
  });

  final String? storageRoot;
  final AppPaths? paths;
  final ValueNotifier<int>? settingsEpoch;

  /// Test seam: open straight into a mini app.
  final int initialTab;

  /// Test seam forwarded to ChatPage; the app leaves it true.
  final bool chatBootLlm;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late int _tab;
  LlmClient? _client;
  SpeechService? _speech;
  double _chatInset = 0;
  bool _selectorMinimized = false;
  bool _chatOverlayOpen = false;
  bool _tutorOverlayOpen = false;
  Future<void> Function()? _openGlobalSettings;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 1 ? 1 : 0;
  }

  void _servicesReady(LlmClient client, SpeechService speech) {
    if (!mounted) return;
    if (identical(_client, client) && identical(_speech, speech)) return;
    setState(() {
      _client = client;
      _speech = speech;
    });
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final client = _client;
    final speech = _speech;
    return Stack(
      children: [
        Positioned.fill(
          child: IndexedStack(
            index: _tab,
            children: [
              ChatPage(
                storageRoot: widget.storageRoot,
                paths: widget.paths,
                settingsEpoch: widget.settingsEpoch,
                bootLlm: widget.chatBootLlm,
                onServicesReady: _servicesReady,
                onGlobalSettingsOpener: (opener) {
                  if (!mounted) return;
                  _openGlobalSettings = opener;
                },
                onContentInsetChanged: (inset) {
                  if (!mounted || inset == _chatInset) return;
                  setState(() => _chatInset = inset);
                },
                onOverlayOpenChanged: (open) {
                  if (!mounted || open == _chatOverlayOpen) return;
                  setState(() => _chatOverlayOpen = open);
                },
              ),
              if (client != null && speech != null)
                TextTutorPage(
                  storageRoot: widget.storageRoot,
                  paths: widget.paths,
                  settingsEpoch: widget.settingsEpoch,
                  client: client,
                  speech: speech,
                  onOpenGlobalSettings: () async {
                    await _openGlobalSettings?.call();
                  },
                  onOverlayOpenChanged: (open) {
                    if (!mounted || open == _tutorOverlayOpen) return;
                    setState(() => _tutorOverlayOpen = open);
                  },
                )
              else
                const Center(child: CircularProgressIndicator()),
            ],
          ),
        ),
        // Floating over every page: no bar, no duplicated title. Hidden while a
        // side menu / settings popup is open so it never covers them.
        if (!(_tab == 0 ? _chatOverlayOpen : _tutorOverlayOpen))
          Positioned(
            top: top + 6,
            // Centre over the active main pane, not over dead space: in Chat
            // the left rail is alive width, so the pill shifts by half it.
            left: _tab == 0 ? _chatInset : 0,
            right: 0,
            child: Center(
              child: _selectorMinimized
                  ? _MiniSwitcher(
                      selected: _tab,
                      onExpand: () =>
                          setState(() => _selectorMinimized = false),
                    )
                  : _FloatingSwitcher(
                      selected: _tab,
                      onSelect: (i) {
                        if (_tab == i) return;
                        setState(() => _tab = i);
                      },
                      onMinimize: () =>
                          setState(() => _selectorMinimized = true),
                    ),
            ),
          ),
      ],
    );
  }
}

class _FloatingSwitcher extends StatelessWidget {
  const _FloatingSwitcher({
    required this.selected,
    required this.onSelect,
    required this.onMinimize,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onMinimize;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      elevation: 6,
      shadowColor: cs.shadow.withValues(alpha: 0.28),
      color: cs.surface.withValues(alpha: 0.96),
      shape: StadiumBorder(
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.8)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _TabButton(
              label: 'Chat',
              icon: Icons.chat_bubble_outline_rounded,
              selected: selected == 0,
              onTap: () => onSelect(0),
            ),
            const SizedBox(width: 4),
            _TabButton(
              label: 'TextTutor',
              icon: Icons.menu_book_rounded,
              selected: selected == 1,
              onTap: () => onSelect(1),
            ),
            const SizedBox(width: 2),
            // Small cross at the right edge, part of the panel, collapses the
            // switcher to its single active-mode icon button.
            InkWell(
              key: const ValueKey('shell-switcher-minimize'),
              onTap: onMinimize,
              customBorder: const CircleBorder(),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Icon(
                  Icons.close_rounded,
                  size: 15,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 2),
          ],
        ),
      ),
    );
  }
}

/// Collapsed switcher: one small floating button with the active mode icon.
/// Tapping it expands the full Chat | TextTutor selector again.
class _MiniSwitcher extends StatelessWidget {
  const _MiniSwitcher({required this.selected, required this.onExpand});

  final int selected;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isChat = selected == 0;
    return Material(
      elevation: 6,
      shadowColor: cs.shadow.withValues(alpha: 0.28),
      color: cs.surface.withValues(alpha: 0.96),
      shape: StadiumBorder(
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.8)),
      ),
      child: InkWell(
        key: const ValueKey('shell-switcher-expand'),
        onTap: onExpand,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Icon(
            isChat
                ? Icons.chat_bubble_outline_rounded
                : Icons.menu_book_rounded,
            size: 17,
            color: cs.primary,
          ),
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? cs.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: ValueKey('shell-tab-${label.toLowerCase()}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
