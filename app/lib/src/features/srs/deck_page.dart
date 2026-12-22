// Deck page (Phase 12) — full-page deck overview with Study + All Cards.
library;

import 'package:flutter/material.dart';

import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';
import '../lookup/word_resolver.dart';
import 'card_editor_page.dart';
import 'kanji_cards.dart';
import 'srs_card.dart';
import 'srs_store.dart';
import 'study_page.dart';

/// One entry point for the editor, shared by the deck overview and the card
/// list. Returns the saved card, or null when the user cancelled.
Future<SrsCard?> openCardEditor(
  BuildContext context,
  SrsStore store, {
  SrsCard? card,
  String languageCode = '',
}) {
  return Navigator.push<SrsCard?>(
    context,
    MaterialPageRoute(
      builder: (_) =>
          CardEditorPage(store: store, card: card, languageCode: languageCode),
    ),
  );
}

class DeckPage extends StatefulWidget {
  const DeckPage({
    super.key,
    required this.store,
    this.languageCode = '',
    this.onSpeakWord,
    this.lookupResolver,
  });

  final SrsStore store;

  /// Active target at the time the deck was opened: stamped onto new cards,
  /// and not used for old cards that already have their own language.
  final String languageCode;

  /// Wired to SpeechService by the chat page. Null in tests that do not care
  /// about speaking, in which case no speaker button is shown.
  final Future<void> Function(String word, String languageCode)? onSpeakWord;

  /// The active pair's lookup backend. Passed to kanji review so both the
  /// kanji's own dictionary entry and tapped deck words use the same Yomitan
  /// lookup as the rest of the app.
  final WordResolver? lookupResolver;

  @override
  State<DeckPage> createState() => _DeckPageState();
}

class _DeckPageState extends State<DeckPage> {
  void _openAllCards() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AllCardsPage(
          store: widget.store,
          languageCode: widget.languageCode,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  void _addCard() async {
    await openCardEditor(
      context,
      widget.store,
      languageCode: widget.languageCode,
    );
    if (mounted) setState(() {});
  }

  Future<void> _startStudy({
    String? languageCode,
    SrsCardCategory? category,
    bool scheduledCategory = false,
    bool kanjiMode = false,
  }) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StudyPage(
          store: widget.store,
          languageCode: languageCode,
          category: category,
          scheduledCategory: scheduledCategory,
          kanjiMode: kanjiMode,
          lookupResolver: widget.lookupResolver,
          onSpeakWord: widget.onSpeakWord,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  /// Offers only the languages that actually have cards in this deck. Cards
  /// from older versions have no code, so they are not offered here — they
  /// still appear in Study All.
  Future<void> _pickStudyLanguage() async {
    final codes = widget.store.distinctLanguageCodes();
    if (codes.isEmpty || !mounted) return;
    final cards = widget.store.allCards();
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: 20,
                right: 20,
                top: 4,
                bottom: 12,
              ),
              child: Text(
                'Study which language?',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            for (final code in codes)
              ListTile(
                key: ValueKey('study-language-$code'),
                leading: const Icon(Icons.style_rounded),
                title: Text('${LanguagePair.nameOf(code)} cards'),
                subtitle: Text(
                  '${cards.where((c) => c.languageCode == code).length} cards',
                ),
                onTap: () => Navigator.pop(context, code),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) await _startStudy(languageCode: picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = DateTime.now().millisecondsSinceEpoch;
    final counts = widget.store.counts(now);
    final total = counts.newCount + counts.learnCount + counts.dueCount;
    final totalCards = widget.store.totalCount;
    final canStudy = totalCards > 0;
    final canStudyCount = total > 0 ? total : totalCards;
    final studyLabel = 'Study All ($canStudyCount)';
    final languageCodes = widget.store.distinctLanguageCodes();
    final howToSayCount = widget.store
        .cardsByCategory(SrsCardCategory.howToSay)
        .length;
    final customDrillCount = widget.store
        .cardsByCategory(
          SrsCardCategory.customDrill,
          languageCode: widget.languageCode,
        )
        .length;
    final showKanji = widget.languageCode == 'ja';
    final kanjiCount = showKanji ? kanjiWordsInStore(widget.store).length : 0;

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
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                const SizedBox(height: 12),
                Icon(Icons.style_rounded, size: 40, color: cs.primary),
                const SizedBox(height: 12),
                Text(
                  'Spaced Repetition',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$totalCards cards in deck',
                  style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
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
                      Container(width: 1, height: 56, color: cs.outlineVariant),
                      _CountChip(
                        label: 'Learn',
                        count: counts.learnCount,
                        color:
                            (Theme.of(context).extension<AppSemanticColors>() ??
                                    AppSemanticColors.light)
                                .warning,
                      ),
                      Container(width: 1, height: 56, color: cs.outlineVariant),
                      _CountChip(
                        label: 'Due',
                        count: counts.dueCount,
                        color: cs.secondary,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                WideAction(
                  height: 44,
                  child: FilledButton.icon(
                    key: const ValueKey('study-all-button'),
                    onPressed: canStudy ? () => _startStudy() : null,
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
                const SizedBox(height: 8),
                WideAction(
                  height: 44,
                  child: OutlinedButton.icon(
                    key: const ValueKey('study-single-language-button'),
                    onPressed: languageCodes.isEmpty
                        ? null
                        : _pickStudyLanguage,
                    icon: const Icon(Icons.translate_rounded, size: 20),
                    label: const Text(
                      'Study single language',
                      style: TextStyle(
                        fontSize: 16,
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
                WideAction(
                  height: 44,
                  child: OutlinedButton.icon(
                    key: const ValueKey('how-to-say-review-button'),
                    onPressed: howToSayCount == 0
                        ? null
                        : () => _startStudy(category: SrsCardCategory.howToSay),
                    icon: const Icon(Icons.translate_rounded, size: 20),
                    label: Text(
                      'Review how to say it ($howToSayCount)',
                      style: const TextStyle(
                        fontSize: 16,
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
                if (customDrillCount > 0) ...[
                  const SizedBox(height: 8),
                  WideAction(
                    height: 44,
                    child: OutlinedButton.icon(
                      key: const ValueKey('custom-drill-cards-study-button'),
                      onPressed: () => _startStudy(
                        category: SrsCardCategory.customDrill,
                        scheduledCategory: true,
                        languageCode: widget.languageCode.isEmpty
                            ? null
                            : widget.languageCode,
                      ),
                      icon: const Icon(Icons.extension_rounded, size: 20),
                      label: Text(
                        'Study CustomDrill cards ($customDrillCount)',
                        style: const TextStyle(
                          fontSize: 16,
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
                ],
                if (showKanji) ...[
                  const SizedBox(height: 8),
                  WideAction(
                    height: 44,
                    child: OutlinedButton.icon(
                      key: const ValueKey('kanji-review-button'),
                      onPressed: kanjiCount == 0
                          ? null
                          : () => _startStudy(kanjiMode: true),
                      icon: const Icon(Icons.language_rounded, size: 20),
                      label: Text(
                        'Review kanji ($kanjiCount)',
                        style: const TextStyle(
                          fontSize: 16,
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
                ],
                const SizedBox(height: 8),
                WideAction(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: totalCards == 0 ? null : _openAllCards,
                    icon: const Icon(Icons.view_list_rounded, size: 20),
                    label: Text(
                      'All Cards ($totalCards)',
                      style: const TextStyle(
                        fontSize: 16,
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
                WideAction(
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: _addCard,
                    icon: const Icon(Icons.add_card_rounded, size: 20),
                    label: const Text(
                      'Add a card',
                      style: TextStyle(
                        fontSize: 16,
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
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AllCardsPage extends StatefulWidget {
  const AllCardsPage({super.key, required this.store, this.languageCode = ''});

  final SrsStore store;
  final String languageCode;
  @override
  State<AllCardsPage> createState() => _AllCardsPageState();
}

class _AllCardsPageState extends State<AllCardsPage> {
  void _addCard() async {
    await openCardEditor(
      context,
      widget.store,
      languageCode: widget.languageCode,
    );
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
                separatorBuilder: (context, index) => const SizedBox(height: 8),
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
                        horizontal: 12,
                        vertical: 8,
                      ),
                      title: Text(
                        c.expression,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      // A real two-line row. The full sentence and notes live
                      // in the card editor; repeating them here made every row
                      // five lines tall and hid most of the deck behind a
                      // scrollbar. The first two lines still identify the card.
                      subtitle: Text(
                        [
                          '${c.reading} · ${c.glossesJson}',
                          if (c.contextSentence.isNotEmpty)
                            '「${c.contextSentence}」',
                          if (c.notes.isNotEmpty) 'Note: ${c.notes}',
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      isThreeLine: false,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: ValueKey('edit-card-${c.id}'),
                            tooltip: 'Edit ${c.expression}',
                            icon: Icon(Icons.edit_outlined, color: cs.primary),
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
                                      onPressed: () =>
                                          Navigator.pop(ctx, false),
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
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        label,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    ],
  );
}
