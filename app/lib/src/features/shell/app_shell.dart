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
import '../lookup/word_resolver.dart';
import '../chat/chat_page.dart';
import '../custom_drill/custom_drill_page.dart';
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
  WordResolver? _lookupResolver;
  double _chatInset = 0;
  bool _selectorMinimized = false;
  bool _chatOverlayOpen = false;
  bool _tutorOverlayOpen = false;
  bool _drillOverlayOpen = false;
  Future<void> Function()? _openGlobalSettings;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab >= 0 && widget.initialTab <= 2
        ? widget.initialTab
        : 0;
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
                onLookupResolverChanged: (resolver) {
                  if (!mounted || identical(_lookupResolver, resolver)) return;
                  setState(() => _lookupResolver = resolver);
                },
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
              if (client != null && speech != null) ...[
                TextTutorPage(
                  storageRoot: widget.storageRoot,
                  paths: widget.paths,
                  settingsEpoch: widget.settingsEpoch,
                  client: client,
                  speech: speech,
                  lookupResolver: _lookupResolver,
                  onOpenGlobalSettings: () async {
                    await _openGlobalSettings?.call();
                  },
                  onOverlayOpenChanged: (open) {
                    if (!mounted || open == _tutorOverlayOpen) return;
                    setState(() => _tutorOverlayOpen = open);
                  },
                ),
                CustomDrillPage(
                  storageRoot: widget.storageRoot,
                  settingsEpoch: widget.settingsEpoch,
                  client: client,
                  lookupResolver: _lookupResolver,
                  onSpeak: (text, lang) async {
                    try {
                      await speech.speak(text, lang: lang);
                    } catch (_) {
                      // A missing voice must never break a drill.
                    }
                  },
                  onOpenGlobalSettings: () async {
                    await _openGlobalSettings?.call();
                  },
                  onOverlayOpenChanged: (open) {
                    if (!mounted || open == _drillOverlayOpen) return;
                    setState(() => _drillOverlayOpen = open);
                  },
                ),
              ] else ...[
                const Center(child: CircularProgressIndicator()),
                const Center(child: CircularProgressIndicator()),
              ],
            ],
          ),
        ),
        // Floating over every page: no bar, no duplicated title. Hidden while a
        // side menu / settings popup is open so it never covers them.
        if (!(_tab == 0
            ? _chatOverlayOpen
            : _tab == 1
            ? _tutorOverlayOpen
            : _drillOverlayOpen))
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
    // Three labelled tabs plus the collapse cross need a little more room than
    // two did. On a phone-width screen the third label shortens so the pill
    // keeps clear margins for the per-page side buttons.
    final compact = MediaQuery.sizeOf(context).width < 520;
    return Material(
      key: const ValueKey('shell-switcher'),
      elevation: 6,
      shadowColor: cs.shadow.withValues(alpha: 0.28),
      color: cs.surface.withValues(alpha: 0.96),
      shape: StadiumBorder(
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.8)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _TabButton(
              label: 'Chat',
              icon: Icons.chat_bubble_outline_rounded,
              selected: selected == 0,
              compact: compact,
              onTap: () => onSelect(0),
            ),
            const SizedBox(width: 3),
            _TabButton(
              label: 'TextTutor',
              icon: Icons.menu_book_rounded,
              selected: selected == 1,
              compact: compact,
              onTap: () => onSelect(1),
            ),
            const SizedBox(width: 3),
            _TabButton(
              id: 'customdrill',
              label: compact ? 'Drill' : 'CustomDrill',
              icon: Icons.extension_rounded,
              selected: selected == 2,
              compact: compact,
              onTap: () => onSelect(2),
            ),
            const SizedBox(width: 1),
            // Small cross at the right edge, part of the panel, collapses the
            // switcher to its single active-mode icon button.
            InkWell(
              key: const ValueKey('shell-switcher-minimize'),
              onTap: onMinimize,
              customBorder: const CircleBorder(),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.close_rounded,
                  size: 14,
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
    final icon = switch (selected) {
      0 => Icons.chat_bubble_outline_rounded,
      1 => Icons.menu_book_rounded,
      _ => Icons.extension_rounded,
    };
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
          child: Icon(icon, size: 17, color: cs.primary),
        ),
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    this.id,
    required this.label,
    required this.icon,
    required this.selected,
    this.compact = false,
    required this.onTap,
  });

  /// Stable key id when the visible label is shortened on narrow screens.
  final String? id;
  final String label;
  final IconData icon;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? cs.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: ValueKey('shell-tab-${(id ?? label).toLowerCase()}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 4 : 6,
            vertical: 6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: compact ? 13 : 14,
                color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
              SizedBox(width: compact ? 2 : 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: compact ? 10 : 11,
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
