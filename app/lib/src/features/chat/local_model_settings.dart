import 'package:flutter/material.dart';

import '../../core/llm/local_model.dart';
import 'app_toast.dart';

/// Settings page for choosing which local GGUF runs.
///
/// Three states per row, and the distinction is the whole point of the page:
/// **selected**, **available**, and **missing**. A missing model is shown, not
/// hidden — the user is allowed to know the app can run something it does not
/// have. Hiding it would make the catalogue look like an arbitrary list of two
/// on this machine.
///
/// No download button yet. Fetching models is Phase 26d; this page is the
/// selection mechanism that Phase 26d hangs downloads off, and it is deliberately
/// useful on its own so that mechanism is proved before the downloader exists.
class LocalModelSettingsPage extends StatefulWidget {
  const LocalModelSettingsPage({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  /// Currently active model id.
  final String selected;

  /// Called with the new model's id. The caller owns restarting the server,
  /// because only it knows whether the app is currently on local AI.
  final Future<void> Function(LocalModel model) onSelect;

  @override
  State<LocalModelSettingsPage> createState() => _LocalModelSettingsPageState();
}

class _LocalModelSettingsPageState extends State<LocalModelSettingsPage> {
  /// Resolved once in `initState`, not per build. `locate` stats the filesystem
  /// on every call, and a rebuild happens on every progress tick elsewhere in
  /// the app.
  late final Map<String, String?> _paths;

  /// The model the user last chose here, which may differ from the running one
  /// until the restart finishes. Showing the pending selection is honest about
  /// a switch that is still in progress.
  late String _selected = widget.selected;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _paths = {
      for (final m in LocalModelCatalog.all) m.id: LocalModelCatalog.locate(m),
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Local model')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          for (final m in LocalModelCatalog.all) ...[
            _card(context, m, cs),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 8),
          Text(
            'Searched:\n${LocalModelCatalog.searchedPaths().join('\n')}',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: cs.outline),
          ),
          const SizedBox(height: 4),
          Text(
            'Set KOTOBA_MODELS_DIR to use a different folder.',
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: cs.outline),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, LocalModel m, ColorScheme cs) {
    final path = _paths[m.id];
    final available = path != null;
    final isSelected = m.id == _selected;
    final busy = _busy == m.id;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isSelected ? cs.primary.withValues(alpha: 0.08) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isSelected ? cs.primary : cs.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        // A missing model is not selectable: selecting it would take the app
        // from a working model to no model at all.
        onTap: (!available || isSelected || busy) ? null : () => _select(m),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 4),
                child: Icon(
                  isSelected
                      ? Icons.check_circle
                      : available
                          ? Icons.circle_outlined
                          : Icons.cloud_download_outlined,
                  color: isSelected
                      ? cs.primary
                      : available
                          ? cs.outline
                          : cs.outlineVariant,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            m.displayName,
                            style:
                                Theme.of(context).textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          m.sizeLabel,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: cs.outline),
                        ),
                        if (busy) ...[
                          const SizedBox(width: 10),
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      m.blurb,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    if (!available) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Not downloaded — ${m.fileName}',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _select(LocalModel m) async {
    setState(() => _busy = m.id);
    try {
      await widget.onSelect(m);
      if (!mounted) return;
      setState(() => _selected = m.id);
      showAppToast(context, 'Switched to ${m.displayName}.',
          icon: Icons.memory_rounded);
    } catch (e) {
      if (!mounted) return;
      showAppToast(context, 'Could not switch: $e',
          icon: Icons.error_outline_rounded, duration: const Duration(seconds: 6));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }
}