// Deck page (Phase 12) — full-page deck overview with Study + All Cards.
library;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'card_editor_page.dart';
import 'srs_card.dart';
import 'srs_store.dart';
import 'study_page.dart';

/// One entry point for the editor, shared by the deck overview and the card
/// list. Returns the saved card, or null when the user cancelled.
Future<SrsCard?> openCardEditor(
  BuildContext context,
  SrsStore store, {
  SrsCard? card,
}) {
  return Navigator.push<SrsCard?>(
    context,
    MaterialPageRoute(
      builder: (_) => CardEditorPage(store: store, card: card),
    ),
  );
}

class DeckPage extends StatefulWidget {
  const DeckPage({super.key, required this.store});
  final SrsStore store;

  @override
  State<DeckPage> createState() => _DeckPageState();
}

class _DeckPageState extends State<DeckPage> {
  void _openAllCards() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AllCardsPage(store: widget.store)),
    );
    if (mounted) setState(() {});
  }

  void _addCard() async {
    await openCardEditor(context, widget.store);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now().millisecondsSinceEpoch;
    final counts = widget.store.counts(now);
    final total = counts.newCount + counts.learnCount + counts.dueCount;
    final totalCards = widget.store.totalCount;
    final canStudy = totalCards > 0;
    final studyLabel = total > 0
        ? 'Study ($total)'
        : 'Review All ($totalCards)';

    return Scaffold(
      appBar: AppBar(title: const Text('Cards'), centerTitle: true),
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [cs.surfaceContainerLow, cs.surface],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Icon(Icons.style_rounded, size: 48, color: cs.primary),
                const SizedBox(height: 12),
                Text(
                  'Spaced Repetition',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$totalCards cards in deck',
                  style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(AppRadii.card),
                    border: Border.all(color: cs.outlineVariant),
                    boxShadow: [
                      BoxShadow(
                        color: cs.shadow.withValues(alpha: 0.1),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _CountChip(
                        label: 'New',
                        count: counts.newCount,
                        color: cs.primary,
                      ),
                      Container(width: 1, height: 40, color: cs.outlineVariant),
                      _CountChip(
                        label: 'Learn',
                        count: counts.learnCount,
                        color:
                            (Theme.of(context).extension<AppSemanticColors>() ??
                                    AppSemanticColors.light)
                                .warning,
                      ),
                      Container(width: 1, height: 40, color: cs.outlineVariant),
                      _CountChip(
                        label: 'Due',
                        count: counts.dueCount,
                        color: cs.secondary,
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton.icon(
                    onPressed: canStudy
                        ? () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => StudyPage(store: widget.store),
                              ),
                            );
                            if (mounted) setState(() {});
                          }
                        : null,
                    icon: const Icon(Icons.school_rounded, size: 22),
                    label: Text(
                      studyLabel,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton.icon(
                    onPressed: totalCards == 0 ? null : _openAllCards,
                    icon: const Icon(Icons.view_list_rounded, size: 20),
                    label: Text(
                      'All Cards ($totalCards)',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: OutlinedButton.icon(
                    onPressed: _addCard,
                    icon: const Icon(Icons.add_card_rounded, size: 20),
                    label: const Text(
                      'Add a card',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (totalCards == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Tap a word → Add to deck to create cards.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                const Spacer(flex: 1),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AllCardsPage extends StatefulWidget {
  const AllCardsPage({super.key, required this.store});
  final SrsStore store;
  @override
  State<AllCardsPage> createState() => _AllCardsPageState();
}

class _AllCardsPageState extends State<AllCardsPage> {
  void _addCard() async {
    await openCardEditor(context, widget.store);
    if (mounted) setState(() {});
  }

  void _editCard(SrsCard card) async {
    await openCardEditor(context, widget.store, card: card);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cards = widget.store.allCards();
    return Scaffold(
      appBar: AppBar(
        title: Text('All Cards (${cards.length})'),
        centerTitle: true,
        actions: [
          IconButton(
            key: const ValueKey('add-card-button'),
            tooltip: 'Add a card',
            icon: const Icon(Icons.add_card_rounded),
            onPressed: _addCard,
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [cs.surfaceContainerLow, cs.surface],
          ),
        ),
        child: cards.isEmpty
            ? Center(
                child: Text(
                  'No cards yet.',
                  style: TextStyle(color: cs.outline),
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: cards.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final c = cards[i];
                  return Container(
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(AppRadii.control),
                      border: Border.all(color: cs.outlineVariant),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      title: Text(
                        c.expression,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${c.reading} · ${c.glossesJson}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '「${c.contextSentence}」',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontStyle: FontStyle.italic,
                                color: cs.onSurfaceVariant.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                            if (c.notes.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Note: ${c.notes}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.tertiary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      isThreeLine: true,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: ValueKey('edit-card-${c.id}'),
                            tooltip: 'Edit ${c.expression}',
                            icon: Icon(
                              Icons.edit_outlined,
                              color: cs.primary,
                            ),
                            onPressed: () => _editCard(c),
                          ),
                          IconButton(
                            key: ValueKey('delete-card-${c.id}'),
                            tooltip: 'Delete ${c.expression}',
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: cs.error,
                            ),
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('Delete card?'),
                                  content: Text(
                                    'Remove "${c.expression}" from deck?',
                                  ),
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
                                widget.store.deleteCard(c.id);
                                setState(() {});
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({
    required this.label,
    required this.count,
    required this.color,
  });
  final String label;
  final int count;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(
        '$count',
        style: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        label,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    ],
  );
}
