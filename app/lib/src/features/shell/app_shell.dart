// The global sub-app selector. It sits above everything and switches the WHOLE
// app between the main speaking partner (Chat) and the first mini app (Decode).
// Both pages stay mounted in an IndexedStack: switching modes must not reboot
// the chat, kill the local engine, or lose an in-flight session.
library;

import 'package:flutter/material.dart';

import '../../core/speech/speech_service.dart';
import '../../core/brain/llm_client.dart';
import '../../core/storage/app_paths.dart';
import '../chat/chat_page.dart';
import '../decode/decode_page.dart';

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
    final cs = Theme.of(context).colorScheme;
    final top = MediaQuery.of(context).padding.top;
    final client = _client;
    final speech = _speech;
    return Column(
      children: [
        Container(
          height: top + 46,
          padding: EdgeInsets.only(top: top),
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border(bottom: BorderSide(color: cs.outlineVariant)),
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(Icons.auto_awesome_rounded, size: 17, color: cs.primary),
              const SizedBox(width: 7),
              Text(
                'Kotobashu',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              const Spacer(),
              _TabButton(
                label: 'Chat',
                icon: Icons.chat_bubble_outline_rounded,
                selected: _tab == 0,
                onTap: () => setState(() => _tab = 0),
              ),
              const SizedBox(width: 4),
              _TabButton(
                label: 'Decode',
                icon: Icons.subject_rounded,
                selected: _tab == 1,
                onTap: () => setState(() => _tab = 1),
              ),
              const SizedBox(width: 10),
            ],
          ),
        ),
        Expanded(
          // Our bar already consumed the system top inset; ChatPage's own
          // SafeArea would otherwise add it a second time.
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: IndexedStack(
              index: _tab,
              children: [
                ChatPage(
                  storageRoot: widget.storageRoot,
                  paths: widget.paths,
                  settingsEpoch: widget.settingsEpoch,
                  bootLlm: widget.chatBootLlm,
                  onServicesReady: _servicesReady,
                ),
                if (client != null && speech != null)
                  DecodePage(
                    storageRoot: widget.storageRoot,
                    paths: widget.paths,
                    settingsEpoch: widget.settingsEpoch,
                    client: client,
                    speech: speech,
                  )
                else
                  const Center(child: CircularProgressIndicator()),
              ],
            ),
          ),
        ),
      ],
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
