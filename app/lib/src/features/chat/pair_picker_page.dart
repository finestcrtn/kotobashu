import 'package:flutter/material.dart';

import '../../core/lang/language_pack.dart';
import '../../core/lang/pair_registry.dart';
import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';

/// Picks the language pair the app runs in.
///
/// **The pair is not a UI preference.** It decides which pack folder every
/// prompt is read from, which script the corrections and translate tools gate
/// on, and which blocklist STT checks transcripts against. Getting it wrong is
/// not a cosmetic mistake, which is why a pack with a missing prompt file is
/// shown as incomplete and cannot be selected — see [AvailablePair.isComplete].
///
/// **Stateful on purpose**, for the same reason the level and voice pages are:
/// this is pushed as a route, so its widget is built once and is not rebuilt
/// when the route underneath calls `setState`. A stateless list would fire its
/// callback, write config.json, and immediately render the old selection, which
/// reads as a dead control.
class PairPickerPage extends StatefulWidget {
  const PairPickerPage({
    super.key,
    required this.pairs,
    required this.currentId,
    required this.onSelected,
    required this.onCreateCustom,
  });

  /// Every pair the install can offer, shipped first then discovered.
  final List<AvailablePair> pairs;

  final String currentId;

  final ValueChanged<LanguagePack> onSelected;

  /// Creates the folder for a new pair and returns it, or null on failure.
  ///
  /// A callback rather than a registry reference so this page does no disk IO
  /// and can be tested with a fixed list. It also cannot be a `const` pair
  /// selector that fakes success: the caller owns the filesystem, so the caller
  /// owns the failure.
  final Future<CustomPairResult> Function(String target, String native)
  onCreateCustom;

  @override
  State<PairPickerPage> createState() => _PairPickerPageState();
}

class _PairPickerPageState extends State<PairPickerPage> {
  late String _current = widget.currentId;

  Future<void> _select(AvailablePair a) async {
    if (a.id == _current) return;
    // An UNFINISHED pack is selectable — the app falls back to the shipped pack
    // per file, so it still produces a working conversation, which is what the
    // plan asked for. But those replies will partly follow another language's
    // rules, so the user is told which files, and by name, before it happens.
    //
    // The alternative — refusing outright — makes the fallback code unreachable
    // and turns "create a pack, start filling it in" into "create a pack, hit a
    // wall, restart from scratch later". The trade is real either way; this one
    // at least tells the user which way it went.
    if (!a.isComplete) {
      final ok = await _confirmUnfinished(a);
      if (ok != true || !mounted) return;
    }
    setState(() => _current = a.id);
    widget.onSelected(a.pack);
  }

  Future<bool?> _confirmUnfinished(AvailablePair a) => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('${a.title} is not finished'),
      content: Text(
        'These files are still the TODO placeholders:\n\n'
        '${a.missing.map((m) => '  • $m').join('\n')}\n\n'
        'Replies will use the built-in English → Japanese rules for those '
        'parts until you write them. The app logs every such fallback.',
        style: const TextStyle(fontSize: 13),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Use it anyway'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Language pair')),
      body: SettingsPageFrame(
        maxWidth: 820,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Kotobashu reads its prompts, level rules and topics from a folder '
                'named after the pair. Changing this changes what the model is '
                'told to be, not just the words it uses.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            for (final a in widget.pairs) _row(a, cs),
            const Divider(height: 32),
            _addRow(cs),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _row(AvailablePair a, ColorScheme cs) {
    final selected = a.id == _current;
    final warn = a.isComplete ? null : cs.tertiary;
    return ListTile(
      // Tappable even when unfinished: the app falls back per file, so the pair
      // genuinely works, and _select asks for confirmation first. Disabling it
      // would make the per-file fallback unreachable and leave a user who has
      // started writing four prompts with no way to try their work.
      onTap: () => _select(a),
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        size: 20,
        color: a.isComplete
            ? (selected ? cs.primary : cs.outline)
            : cs.outline.withValues(alpha: 0.4),
      ),
      title: Text(a.title),
      // The MISSING FILES are on the row, not behind a hover.
      //
      // This was a Tooltip first, and a test caught it: a tooltip is not
      // "shown". On a touch device it needs a long press, so the one thing the
      // user needs in order to finish setting up a custom pack — which files to
      // write — was the one thing they could not see.
      subtitle: Text(
        a.isComplete ? a.id : a.blockedReason,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: warn ?? cs.onSurfaceVariant),
      ),
      trailing: a.isComplete
          ? (a.shipped
                ? Text(
                    'built in',
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  )
                : null)
          : Tooltip(
              // The warning is about CONTENT, not about being unable to select.
              message: 'Still unfinished — will fall back per file',
              child: Icon(Icons.warning_amber_rounded, size: 18, color: warn),
            ),
    );
  }

  Widget _addRow(ColorScheme cs) => ListTile(
    leading: Icon(Icons.add_circle_outline, size: 20, color: cs.primary),
    title: const Text('Add a custom pair…'),
    subtitle: Text(
      'Creates a folder for a pair this build does not ship',
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: cs.onSurfaceVariant),
    ),
    onTap: () => _addCustom(cs),
  );

  Future<void> _addCustom(ColorScheme cs) async {
    final request = await showModalBottomSheet<_NewPairRequest>(
      context: context,
      builder: (_) => const _NewPairSheet(),
    );
    if (request == null || !mounted) return;
    final result = await widget.onCreateCustom(request.target, request.native);
    if (!mounted) return;
    // Say what actually happened. This used to say "Created <id>" unconditionally,
    // which is how a request that had silently done nothing still reported success:
    // the id was built target-first, so "I speak English, I want Russian" resolved
    // to the existing ru-en pack, every file was already present, nothing was
    // written, and the user was told a pair had been created.
    //
    // A pack that ships is SELECTED, because it is complete and it is what the
    // user asked for. A new pack is deliberately not selected: its folder holds
    // only placeholders, and selecting an incomplete pack is what this stage
    // forbids. The parent re-discovers and it appears marked incomplete with the
    // files it still needs.
    if (result.outcome == CustomPairOutcome.alreadyShipped &&
        result.pack != null) {
      widget.onSelected(result.pack!);
    }
    final message = result.message ?? 'Created ${result.pack?.id ?? ""}.';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.outcome == CustomPairOutcome.created
              ? '$message It stays unselected until master.md, suggest.md, '
                    'translate.md and correct.md exist — see the README in the '
                    'folder.'
              : message,
        ),
        duration: const Duration(seconds: 6),
      ),
    );
  }
}

/// Asks for the two codes and creates the folder.
class _NewPairSheet extends StatefulWidget {
  const _NewPairSheet();

  @override
  State<_NewPairSheet> createState() => _NewPairSheetState();
}

class _NewPairSheetState extends State<_NewPairSheet> {
  String _target = LanguagePair.supportedLanguages.first;
  String _native = LanguagePair.supportedLanguages.last;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final same = _target == _native;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'New language pair',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'This creates an empty folder. You then write its four prompt '
              'files yourself — Kotobashu will not fill them in for you, because '
              'copying the Japanese prompts into a Russian pack produces a pack '
              'that is installed and behaves as Japanese.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            _axis('I speak', _native, LanguagePair.nameOf, cs, (v) {
              setState(() => _native = v);
            }),
            const SizedBox(height: 8),
            _axis('I am learning', _target, LanguagePair.nameOf, cs, (v) {
              setState(() => _target = v);
            }),
            if (same) ...[
              const SizedBox(height: 10),
              Text(
                'Pick two different languages.',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: cs.error),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: same ? null : _create,
              child: const Text('Create folder'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _axis(
    String label,
    String value,
    String Function(String) nameOf,
    ColorScheme cs,
    ValueChanged<String> onChanged,
  ) => Row(
    children: [
      SizedBox(
        width: 110,
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
      ),
      Expanded(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          underline: const SizedBox.shrink(),
          items: [
            for (final c in PairRegistry.candidateNatives())
              DropdownMenuItem(value: c, child: Text(nameOf(c))),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    ],
  );

  void _create() {
    // The sheet does no disk IO. It returns the request and the page above
    // creates the folder, so the failure path has one owner and a file write
    // never happens inside a bottom sheet's State.
    Navigator.of(context)
        .pop(_NewPairRequest(target: _target, native: _native));
  }
}

/// A request to create a pack folder, handed back from the sheet.
class _NewPairRequest {
  const _NewPairRequest({required this.target, required this.native});
  final String target;
  final String native;
}
