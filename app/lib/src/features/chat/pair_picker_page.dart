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
/// called out before it is selected — see [_confirmUnfinished].
///
/// The old design listed every installed pair in one long, scrolling column.
/// A language is a much better index than a list of pairs: two short pickers
/// ("I speak" / "I am learning") reach any combination in two taps, and a
/// search box removes the scrolling entirely. This page is the same route as
/// before; only the way into a pair changed, not what happens on the way out
/// (the callback still goes straight to `ChatPage._applyPack`).
///
/// **Stateful on purpose**, for the same reason the level and voice pages are:
/// this is pushed as a route, so its widget is built once and is not rebuilt
/// when the route underneath calls `setState`. A stateless picker would fire its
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
  late String _native;
  late String _target;
  late String _currentId;

  @override
  void initState() {
    super.initState();
    _currentId = widget.currentId;
    // Start on the pair that is actually running, so simply opening the page
    // and tapping "Use this pair" is a no-op rather than a surprise change.
    AvailablePair? current;
    for (final a in widget.pairs) {
      if (a.id == widget.currentId) {
        current = a;
        break;
      }
    }
    _native = current?.native ?? LanguagePair.engJpFallbackNative;
    _target = current?.target ?? LanguagePair.engJpFallbackTarget;
  }

  /// The installed pack for the two chosen languages, if there is one.
  ///
  /// Match on the pack's language FIELDS, never on its id: shipped packs use
  /// human-readable ids (`eng-jp`) while a discovered one is `<native>-<target>`
  /// (`en-ja`). Those two describe the same English→Japanese pair and must not
  /// create two folders or ask the user to choose between them.
  AvailablePair? get _matched {
    for (final a in widget.pairs) {
      if (a.pack.native == _native && a.pack.target == _target) return a;
    }
    return null;
  }

  bool get _isCurrent {
    final m = _matched;
    return m != null && m.id == widget.currentId;
  }

  /// Changing one side to the other's language swaps them. Two pickers that
  /// can end up on the same language are a trap: the pair id would be rejected
  /// by [PairRegistry.createCustom] and the button would silently do nothing.
  void _setNative(String v) {
    if (v == _native) return;
    setState(() {
      if (v == _target) _target = _native;
      _native = v;
    });
  }

  void _setTarget(String v) {
    if (v == _target) return;
    setState(() {
      if (v == _native) _native = _target;
      _target = v;
    });
  }

  Future<void> _pick({required bool native}) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LanguageSheet(
        title: native ? 'Language you speak' : 'Language you are learning',
        selected: native ? _native : _target,
        exclude: native ? _target : _native,
      ),
    );
    if (code == null || !mounted) return;
    native ? _setNative(code) : _setTarget(code);
  }

  Future<void> _usePair() async {
    final matched = _matched;
    if (matched != null) {
      await _select(matched);
      return;
    }
    // No pack for this combination yet. Creating it used to live behind a
    // separate "Add a custom pair…" tile; now it is just what happens when you
    // pick a language the install does not ship. The folder starts with TODO
    // placeholders, so it is deliberately NOT activated here.
    final result = await widget.onCreateCustom(_target, _native);
    if (!mounted) return;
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

  Future<void> _select(AvailablePair a) async {
    if (a.id == _currentId) return;
    // An UNFINISHED pack is selectable — the app falls back to the shipped pack
    // per file, so it still produces a working conversation, which is what the
    // plan asked for. But those replies will partly follow another language's
    // rules, so the user is told which files, and by name, before it happens.
    if (!a.isComplete) {
      final ok = await _confirmUnfinished(a);
      if (ok != true || !mounted) return;
    }
    _currentId = a.id;
    widget.onSelected(a.pack);
    if (mounted) setState(() {});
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
    final matched = _matched;
    return Scaffold(
      appBar: AppBar(title: const Text('Language pair')),
      body: SettingsPageFrame(
        maxWidth: 620,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
          children: [
            Text(
              'Pick the language you already speak, then the one you want to '
              'learn. Kotobashu keeps a separate pack of prompts for every '
              'combination, so changing this changes what the model is told to '
              'be — not just the words it uses.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            _axisTile(
              label: 'I speak',
              code: _native,
              icon: Icons.record_voice_over_outlined,
              cs: cs,
              onTap: () => _pick(native: true),
            ),
            const SizedBox(height: 10),
            _axisTile(
              label: 'I am learning',
              code: _target,
              icon: Icons.school_outlined,
              cs: cs,
              onTap: () => _pick(native: false),
            ),
            const SizedBox(height: 20),
            _status(matched, cs),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _usePair,
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(_isCurrent ? 'This pair is active' : 'Use this pair'),
            ),
            const SizedBox(height: 12),
            Text(
              'No scrolling through pairs: choose any two languages above. If '
              'this build does not ship a pack for them, an empty one is '
              'created for you to fill in.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _axisTile({
    required String label,
    required String code,
    required IconData icon,
    required ColorScheme cs,
    required VoidCallback onTap,
  }) => Card(
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      onTap: onTap,
      leading: Icon(icon, color: cs.primary),
      title: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: cs.onSurfaceVariant),
      ),
      subtitle: Text(
        LanguagePair.nameOf(code),
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(color: cs.onSurface),
      ),
      trailing: Icon(Icons.arrow_drop_down_rounded, color: cs.onSurfaceVariant),
    ),
  );

  Widget _status(AvailablePair? matched, ColorScheme cs) {
    if (matched == null) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.add_circle_outline, color: cs.tertiary),
          title: Text(
            '${LanguagePair.nameOf(_native)} → ${LanguagePair.nameOf(_target)}',
          ),
          subtitle: Text(
            'No pack yet — "Use this pair" creates an empty one.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.tertiary),
          ),
        ),
      );
    }
    final warn = matched.isComplete ? null : cs.tertiary;
    return Card(
      child: ListTile(
        leading: Icon(
          matched.isComplete
              ? Icons.check_circle_outline
              : Icons.warning_amber_rounded,
          color: warn ?? cs.primary,
        ),
        title: Text(matched.title),
        subtitle: Text(
          matched.isComplete ? matched.id : matched.blockedReason,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: warn ?? cs.onSurfaceVariant),
        ),
        trailing: matched.shipped && matched.isComplete
            ? Text(
                'built in',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              )
            : null,
      ),
    );
  }
}

/// A searchable list of the 31 supported languages.
///
/// A `DropdownButton` would still mean scrolling through 31 entries to reach
/// the one you want. A filter box turns that into two keystrokes, which is the
/// whole point of this redesign.
class _LanguageSheet extends StatefulWidget {
  const _LanguageSheet({
    required this.title,
    required this.selected,
    required this.exclude,
  });

  final String title;
  final String selected;
  final String exclude;

  @override
  State<_LanguageSheet> createState() => _LanguageSheetState();
}

class _LanguageSheetState extends State<_LanguageSheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<String> get _codes {
    final q = _query.text.trim().toLowerCase();
    final codes =
        LanguagePair.supportedLanguages
            .where((c) => c != widget.exclude)
            .toList()
          ..sort(
            (a, b) =>
                LanguagePair.nameOf(a)
                    .toLowerCase()
                    .compareTo(LanguagePair.nameOf(b).toLowerCase()),
          );
    if (q.isEmpty) return codes;
    return codes
        .where(
          (c) =>
              LanguagePair.nameOf(c).toLowerCase().contains(q) || c.contains(q),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final codes = _codes;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.72,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: cs.outline.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                widget.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _query,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Search languages',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: codes.isEmpty
                    ? Center(
                        child: Text(
                          'No language matches "${_query.text}"',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      )
                    : ListView.builder(
                        itemCount: codes.length,
                        itemBuilder: (context, i) {
                          final code = codes[i];
                          final selected = code == widget.selected;
                          return ListTile(
                            leading: Icon(
                              selected
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              size: 20,
                              color: selected ? cs.primary : cs.outline,
                            ),
                            title: Text(LanguagePair.nameOf(code)),
                            subtitle: Text(code),
                            onTap: () => Navigator.of(context).pop(code),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
