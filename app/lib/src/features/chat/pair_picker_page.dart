import 'package:flutter/material.dart';

import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';

/// Picks the language pair the app runs in.
///
/// Every pair of the 31 supported languages works out of the box: prompts are
/// universal and the app only injects the active target/native language names
/// and any language-specific rule injections. There is no built-in/custom pair
/// split and no files to write.
class PairPickerPage extends StatefulWidget {
  const PairPickerPage({
    super.key,
    required this.current,
    required this.onSelected,
  });

  final LanguagePair current;
  final ValueChanged<LanguagePair> onSelected;

  @override
  State<PairPickerPage> createState() => _PairPickerPageState();
}

class _PairPickerPageState extends State<PairPickerPage> {
  late String _native;
  late String _target;

  @override
  void initState() {
    super.initState();
    _native = widget.current.native_;
    _target = widget.current.target;
  }

  Future<void> _pick({required bool native}) async {
    final exclude = native ? _target : _native;
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LanguageSheet(
        title: native ? 'Language you speak' : 'Language you are learning',
        selected: native ? _native : _target,
        allowed: LanguagePair.supportedLanguages,
        exclude: exclude,
      ),
    );
    if (code == null || !mounted) return;
    setState(() {
      if (native) {
        _native = code;
      } else {
        _target = code;
      }
    });
    if (_native != widget.current.native_ || _target != widget.current.target) {
      widget.onSelected(LanguagePair(target: _target, native_: _native));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Language pair')),
      body: SettingsPageFrame(
        maxWidth: 620,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            Text(
              'Choose the language you speak and the language you are '
              'learning. Every combination works out of the box — prompts are '
              'universal and language rules are injected automatically. Edit '
              'prompts and injections in Settings → Prompts.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            _axisTile(
              label: 'I speak',
              code: _native,
              icon: Icons.record_voice_over_outlined,
              cs: cs,
              onTap: () => _pick(native: true),
            ),
            const SizedBox(height: 8),
            _axisTile(
              label: 'I am learning',
              code: _target,
              icon: Icons.school_outlined,
              cs: cs,
              onTap: () => _pick(native: false),
            ),
            const SizedBox(height: 16),
            Card(
              child: ListTile(
                leading: Icon(Icons.check_circle_outline, color: cs.primary),
                title: Text(
                  '${LanguagePair.nameOf(_native)} → '
                  '${LanguagePair.nameOf(_target)}',
                ),
                subtitle: Text(
                  'Active language pair',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'A chat keeps the pair it was created with. Changing the pair '
              'starts a new chat if the current one already has messages.',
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
}

class _LanguageSheet extends StatefulWidget {
  const _LanguageSheet({
    required this.title,
    required this.selected,
    required this.allowed,
    this.exclude,
  });

  final String title;
  final String selected;
  final Iterable<String> allowed;
  final String? exclude;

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
    final codes = widget.allowed.where((c) => c != widget.exclude).toList()
      ..sort(
        (a, b) => LanguagePair.nameOf(a)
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
        padding: const EdgeInsets.all(16),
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
              Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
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
