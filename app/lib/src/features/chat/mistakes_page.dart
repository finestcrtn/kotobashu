// Mistakes page (Phase 13) — every real mistake the app ever corrected.
//
// Full-page list fed by [MistakeStore] (`references/mistakes_log.jsonl`):
// git-style diff (original struck red → corrected green), one bullet per
// explanation, repeat-count badge. Delete-one (with confirm) + clear-all.
// Read-only view of history — entries are written only by the corrections
// flow in chat_page.
library;

import 'package:flutter/material.dart';

import 'mistake_store.dart';
import '../../core/text/diff_words.dart';
import '../../core/theme/app_theme.dart';

class MistakesPage extends StatefulWidget {
  const MistakesPage({super.key, required this.store, required this.pair});

  final MistakeStore store;

  /// The language pair being studied. The bank is one file for every pair, so
  /// this is what keeps a Russian card off the Japanese list. Records from
  /// before pairs existed carry no pair and are shown for every pair — see
  /// [MistakeEntry.belongsTo].
  ///
  /// Required rather than defaulted: a wrong value here shows the user the wrong
  /// history, and a default would make that silent.
  final String? pair;

  @override
  State<MistakesPage> createState() => _MistakesPageState();
}

class _MistakesPageState extends State<MistakesPage> {
  Future<void> _confirmDelete(MistakeEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete mistake?'),
        content: Text('Remove "${e.original}" from your mistakes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      // Scoped to the same pair the list showed, so deleting cannot remove
      // another pair's card that happens to share the text.
      await widget.store.delete(e.original, pair: widget.pair);
      if (mounted) setState(() {});
    }
  }

  Future<void> _confirmClearAll(int count) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all mistakes?'),
        content: Text('Remove all $count mistakes? This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (ok == true) {
      // Wipe everything, not just this pair: the button says "all", and a
      // per-pair clear would silently keep data the user cannot see.
      await widget.store.clear();
      if (mounted) setState(() {});
    }
  }

  /// Total occurrences, plus the unique-entry count whenever repeats exist.
  String _summary() {
    final n = widget.store.entriesFor(widget.pair).length;
    final total = widget.store.totalCountFor(widget.pair);
    final plural = n == 1 ? '' : 's';
    return total == n ? '$n mistake$plural' : '$total mistakes · $n unique';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final entries = widget.store.entriesFor(widget.pair);

    return Scaffold(
      appBar: AppBar(
        title: Text('Mistakes (${entries.length})'),
        centerTitle: true,
        actions: [
          if (entries.isNotEmpty)
            IconButton(
              tooltip: 'Clear all',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () => _confirmClearAll(entries.length),
            ),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [cs.surfaceContainerLow, cs.surface],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    Icon(Icons.spellcheck_rounded, size: 20, color: cs.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        entries.isEmpty ? 'No mistakes logged' : _summary(),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SettingsPageFrame(
                  maxWidth: 920,
                  child: entries.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.spellcheck_rounded,
                                size: 48,
                                color: cs.primary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'No mistakes yet — nice work!\n'
                                'Corrected messages will appear here.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          itemCount: entries.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final e = entries[i];
                            return Container(
                              decoration: BoxDecoration(
                                color: cs.surface,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.control,
                                ),
                                border: Border.all(color: cs.outlineVariant),
                              ),
                              child: ListTile(
                                contentPadding: const EdgeInsets.fromLTRB(
                                  16,
                                  8,
                                  4,
                                  8,
                                ),
                                title: _MistakeTitle(
                                  original: e.original,
                                  corrected: e.corrected,
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: _ExplanationList(
                                          joined: e.explanations,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Padding(
                                        padding: const EdgeInsets.only(top: 1),
                                        child: Text(
                                          '×${e.count}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: cs.primary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: cs.error,
                                    size: 20,
                                  ),
                                  tooltip: 'Delete',
                                  onPressed: () => _confirmDelete(e),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders the `\n`-joined explanation blob as one bullet per mistake.
///
/// Single-line explanations are drawn without a bullet so the common
/// one-mistake case stays compact; multi-mistake entries get a bullet list
/// so every explanation is legible and individually addressable.
class _ExplanationList extends StatelessWidget {
  const _ExplanationList({required this.joined});
  final String joined;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = joined
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return const SizedBox.shrink();
    final style = TextStyle(fontSize: 13, color: cs.onSurfaceVariant);
    if (lines.length == 1) {
      return Text(lines.first, style: style);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('• ', style: style.copyWith(color: cs.primary)),
                Expanded(child: Text(l, style: style)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Git-style word diff: wrong parts struck red, corrections green.
class _MistakeTitle extends StatelessWidget {
  const _MistakeTitle({required this.original, required this.corrected});
  final String original;
  final String corrected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final semanticColors =
        Theme.of(context).extension<AppSemanticColors>() ??
        AppSemanticColors.light;
    final segs = diffWords(original, corrected);
    final useful = segs.any((s) => s.op != DiffOp.same);
    if (!useful) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            original,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          Text(
            corrected,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 15,
              color: cs.secondary,
            ),
          ),
        ],
      );
    }
    TextSpan spanFor(DiffSeg s) {
      switch (s.op) {
        case DiffOp.same:
          return TextSpan(
            text: s.text,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              color: cs.onSurface,
            ),
          );
        case DiffOp.del:
          return TextSpan(
            text: s.text,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              color: cs.error,
              decoration: TextDecoration.lineThrough,
              decorationThickness: 2,
            ),
          );
        case DiffOp.ins:
          return TextSpan(
            text: s.text,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 16,
              color: cs.secondary,
              backgroundColor: semanticColors.fixHighlight,
            ),
          );
      }
    }

    return RichText(
      text: TextSpan(children: [for (final s in segs) spanFor(s)]),
    );
  }
}
