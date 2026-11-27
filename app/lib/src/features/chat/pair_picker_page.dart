import 'package:flutter/material.dart';

import '../../core/lang/language_pack.dart';
import '../../core/lang/pair_registry.dart';
import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';

/// Picks the language pair the app runs in.
///
/// **The pair is not a UI preference.** It decides which pack folder every
/// prompt is read from, which script the corrections and translate tools gate
/// on, and which blocklist STT checks transcripts against.
///
/// There are two distinct jobs here, and they are deliberately separate:
///
/// * **Built-in pairs** are a small, fixed set. Pick what you speak, then what
///   you are learning; each selector only offers languages that actually occur
///   in a shipped pair, so every combination you can build is ready to use and
///   selecting the target activates it immediately.
/// * **Custom pairs** are anything else. Both selectors offer all 31 languages,
///   but a combination that already ships is refused with a pointer to the
///   section above. Creating one writes an empty pack folder; it is not
///   activated until its files are written.
///
/// Stateful because this is a pushed route: a stateless picker would fire its
/// callback, write config.json, then immediately render the old selection.
class PairPickerPage extends StatefulWidget {
  const PairPickerPage({
    super.key,
    required this.pairs,
    required this.currentId,
    required this.onSelected,
    required this.onCreateCustom,
    this.onPacksChanged,
    this.referencesDir,
  });

  /// Every pair the install can offer, shipped first then discovered.
  final List<AvailablePair> pairs;

  final String currentId;

  final ValueChanged<LanguagePack> onSelected;

  /// Creates the folder for a new pair. (target, native) argument order.
  final Future<CustomPairResult> Function(String target, String native)
  onCreateCustom;

  /// Re-discovers the pairs after a folder was created. Without this the page
  /// keeps the snapshot it was opened with and the button still says
  /// "Create custom pair" until the picker is opened again.
  final Future<List<AvailablePair>> Function()? onPacksChanged;

  /// The install's real references folder. Shown verbatim in the guide so the
  /// instructions are correct on macOS and Linux too, without hardcoding a
  /// machine-specific XDG path in the app binary.
  final String? referencesDir;

  @override
  State<PairPickerPage> createState() => _PairPickerPageState();
}

class _PairPickerPageState extends State<PairPickerPage> {
  /// The shipped pairs are the only source for section A's language lists.
  static final List<LanguagePack> _shipped = LanguagePack.all;

  late String _currentId;

  // Built-in selection.
  late String _builtNative;
  late String _builtTarget;

  // Custom selection.
  late String _customNative;
  late String _customTarget;

  bool _guideOpen = false;

  /// Owned by the page so a newly created folder can be reflected immediately.
  late List<AvailablePair> _pairs;

  @override
  void initState() {
    super.initState();
    _pairs = widget.pairs;
    _currentId = widget.currentId;

    final current = _packById(widget.currentId);
    if (current != null && current.shipped) {
      _builtNative = current.pack.native;
      _builtTarget = current.pack.target;
    } else {
      _builtNative = _shipped.first.native;
      _builtTarget = _shipped.first.target;
    }

    // Start the custom side on a combination that is definitely not built in.
    _customNative = LanguagePair.supportedLanguages.first;
    _customTarget = LanguagePair.supportedLanguages.last;
    if (LanguagePack.shippedFor(_customTarget, _customNative) != null) {
      _customTarget = LanguagePair.supportedLanguages.firstWhere(
        (c) =>
            c != _customNative &&
            LanguagePack.shippedFor(c, _customNative) == null,
      );
    }
  }

  AvailablePair? _packById(String id) {
    for (final a in _pairs) {
      if (a.id == id) return a;
    }
    return null;
  }

  // ------------------------------------------------------------ section A

  /// Languages that occur as the native side of a shipped pair.
  List<String> get _builtNatives {
    final out = <String>{};
    for (final p in _shipped) {
      out.add(p.native);
    }
    return out.toList();
  }

  /// Targets available for a given native, from shipped pairs only.
  List<String> _builtTargetsFor(String native) {
    final out = <String>{};
    for (final p in _shipped) {
      if (p.native == native) out.add(p.target);
    }
    return out.toList();
  }

  LanguagePack? get _builtPack =>
      LanguagePack.shippedFor(_builtTarget, _builtNative);

  bool get _builtIsActive => _builtPack != null && _builtPack!.id == _currentId;

  void _setBuiltNative(String v) {
    if (v == _builtNative) return;
    setState(() {
      _builtNative = v;
      final targets = _builtTargetsFor(v);
      if (!targets.contains(_builtTarget)) _builtTarget = targets.first;
    });
  }

  Future<void> _pick({required bool builtIn, required bool native}) async {
    final allowed = builtIn
        ? (native ? _builtNatives : _builtTargetsFor(_builtNative))
        : LanguagePair.supportedLanguages;
    final current = builtIn
        ? (native ? _builtNative : _builtTarget)
        : (native ? _customNative : _customTarget);
    final exclude = builtIn ? null : (native ? _customTarget : _customNative);

    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LanguageSheet(
        title: builtIn
            ? (native ? 'Language you speak' : 'Language you are learning')
            : (native
                  ? 'Custom: language you speak'
                  : 'Custom: language to learn'),
        selected: current,
        allowed: allowed,
        exclude: exclude,
      ),
    );
    if (code == null || !mounted) return;

    if (builtIn) {
      if (native) {
        _setBuiltNative(code);
        // Changing ONLY the native language can complete a built-in pair too:
        // ru-jp -> en-jp keeps the target ja, so the old code (which activated
        // only on target picks) left the app on the previous pair until the
        // user picked something else and came back.
        final pack = LanguagePack.shippedFor(_builtTarget, _builtNative);
        if (pack != null) await _activate(pack);
      } else {
        setState(() => _builtTarget = code);
        // Picking the target completes a built-in pair — activate it now.
        final pack = LanguagePack.shippedFor(_builtTarget, _builtNative);
        if (pack != null) await _activate(pack);
      }
    } else {
      if (native) {
        if (code == _customTarget) {
          _customTarget = _customNative;
        }
        _customNative = code;
      } else {
        if (code == _customNative) {
          _customNative = _customTarget;
        }
        _customTarget = code;
      }
      setState(() {});
    }
  }

  // ------------------------------------------------------------ section B

  AvailablePair? get _customMatch {
    for (final a in _pairs) {
      if (a.shipped) continue;
      if (a.pack.native == _customNative && a.pack.target == _customTarget) {
        return a;
      }
    }
    return null;
  }

  bool get _customAlreadyBuiltIn =>
      LanguagePack.shippedFor(_customTarget, _customNative) != null;

  Future<void> _useCustom() async {
    if (_customAlreadyBuiltIn) return;
    final existing = _customMatch;
    if (existing != null) {
      // A folder already exists: activating it is the useful action.
      await _activate(existing.pack);
      return;
    }
    final result = await widget.onCreateCustom(_customTarget, _customNative);
    if (!mounted) return;
    if (result.outcome == CustomPairOutcome.alreadyShipped &&
        result.pack != null) {
      await _activate(result.pack!);
    }
    // A folder just appeared on disk. Re-run discovery so the status card and
    // the button switch to "Open existing custom pair" in THIS route, not only
    // after the user leaves and comes back.
    if (result.outcome == CustomPairOutcome.created ||
        result.outcome == CustomPairOutcome.alreadyExisted) {
      final fresh = await widget.onPacksChanged?.call();
      if (!mounted) return;
      if (fresh != null) setState(() => _pairs = fresh);
    }
    final message = result.message ?? 'Created ${result.pack?.id ?? ""}.';
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.outcome == CustomPairOutcome.created
              ? '$message It stays unselected until its prompt files are '
                    'written — see the expandable guide above and the README in '
                    'the folder.'
              : message,
        ),
        duration: const Duration(seconds: 6),
      ),
    );
  }

  // ------------------------------------------------------------ shared

  Future<void> _activate(LanguagePack pack) async {
    // Find the freshest AvailablePair for this pack: a custom folder may have
    // been created during this page's lifetime.
    AvailablePair? pair;
    for (final a in _pairs) {
      if (a.pack.native == pack.native && a.pack.target == pack.target) {
        pair = a;
        break;
      }
    }
    pair ??= AvailablePair(
      pack: pack,
      dir: '',
      missing: const [],
      shipped: pack.shipped,
    );
    if (pair.id == _currentId) return;
    if (!pair.isComplete) {
      final ok = await _confirmUnfinished(pair);
      if (ok != true || !mounted) return;
    }
    _currentId = pair.id;
    widget.onSelected(pair.pack);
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
    return Scaffold(
      appBar: AppBar(title: const Text('Language pair')),
      body: SettingsPageFrame(
        maxWidth: 620,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            Text(
              'A chat is tied to the pair it was created with. Choose a ready '
              'pair below to switch this chat, or make a custom one further '
              'down. Each pair owns its prompts, levels and topics.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            _sectionTitle(Icons.auto_awesome_outlined, 'Ready-made pairs', cs),
            const SizedBox(height: 8),
            _axisTile(
              label: 'I speak',
              code: _builtNative,
              icon: Icons.record_voice_over_outlined,
              cs: cs,
              onTap: () => _pick(builtIn: true, native: true),
            ),
            const SizedBox(height: 8),
            _axisTile(
              label: 'I am learning',
              code: _builtTarget,
              icon: Icons.school_outlined,
              cs: cs,
              onTap: () => _pick(builtIn: true, native: false),
            ),
            const SizedBox(height: 12),
            _builtStatus(cs),
            const SizedBox(height: 24),
            _sectionTitle(Icons.tune_rounded, 'Custom language pairs', cs),
            const SizedBox(height: 8),
            _axisTile(
              label: 'My language',
              code: _customNative,
              icon: Icons.record_voice_over_outlined,
              cs: cs,
              onTap: () => _pick(builtIn: false, native: true),
            ),
            const SizedBox(height: 8),
            _axisTile(
              label: 'Language to learn',
              code: _customTarget,
              icon: Icons.school_outlined,
              cs: cs,
              onTap: () => _pick(builtIn: false, native: false),
            ),
            const SizedBox(height: 12),
            _customStatus(cs),
            const SizedBox(height: 12),
            WideAction(
              height: 44,
              child: FilledButton.icon(
                onPressed: _customAlreadyBuiltIn ? null : _useCustom,
                icon: const Icon(Icons.add_circle_outline, size: 18),
                label: Text(
                  _customAlreadyBuiltIn
                      ? 'Already built in — choose it above'
                      : (_customMatch != null
                            ? 'Open existing custom pair'
                            : 'Create custom pair'),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _guide(cs),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(IconData icon, String text, ColorScheme cs) => Row(
    children: [
      Icon(icon, size: 18, color: cs.primary),
      const SizedBox(width: 8),
      Text(
        text,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
      ),
    ],
  );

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

  Widget _builtStatus(ColorScheme cs) {
    final pack = _builtPack;
    if (pack == null) return const SizedBox.shrink();
    return Card(
      child: ListTile(
        leading: Icon(
          _builtIsActive
              ? Icons.check_circle_outline
              : Icons.arrow_forward_rounded,
          color: cs.primary,
        ),
        title: Text(pack.title),
        subtitle: Text(
          _builtIsActive
              ? 'Active in this chat'
              : 'Tap a language above to switch',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
        trailing: Text(
          'built in',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _customStatus(ColorScheme cs) {
    if (_customAlreadyBuiltIn) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.info_outline, color: cs.tertiary),
          title: Text(
            '${LanguagePair.nameOf(_customNative)} → '
            '${LanguagePair.nameOf(_customTarget)}',
          ),
          subtitle: Text(
            'This combination already ships — select it in Ready-made pairs.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: cs.tertiary),
          ),
        ),
      );
    }
    final existing = _customMatch;
    if (existing != null) {
      final warn = existing.isComplete ? null : cs.tertiary;
      return Card(
        child: ListTile(
          leading: Icon(
            existing.isComplete
                ? Icons.check_circle_outline
                : Icons.warning_amber_rounded,
            color: warn ?? cs.primary,
          ),
          title: Text(existing.title),
          subtitle: Text(
            existing.isComplete ? existing.id : existing.blockedReason,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: warn ?? cs.onSurfaceVariant),
          ),
        ),
      );
    }
    return Card(
      child: ListTile(
        leading: Icon(Icons.add_circle_outline, color: cs.tertiary),
        title: Text(
          '${LanguagePair.nameOf(_customNative)} → '
          '${LanguagePair.nameOf(_customTarget)}',
        ),
        subtitle: Text(
          'No pack yet — the button creates an empty one.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: cs.tertiary),
        ),
      ),
    );
  }

  Widget _guide(ColorScheme cs) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: Icon(Icons.help_outline, color: cs.primary),
          title: const Text('How to make a custom pair'),
          trailing: Icon(
            _guideOpen ? Icons.expand_less : Icons.expand_more,
            color: cs.primary,
          ),
          onTap: () => setState(() => _guideOpen = !_guideOpen),
        ),
        if (_guideOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(40, 0, 16, 16),
            child: Text(
              'ADD A PAIR WITH FILES ONLY — NO REBUILD NEEDED\n\n'
              '1. Press "Create custom pair" above. The app makes the folder '
              'for you, with the right name and a TODO hint in every file. '
              'On this install it is here:\n'
              '   ${widget.referencesDir ?? '(the references folder in your app data)'}\n'
              'Windows usually resolves this to '
              '%APPDATA%\\com.kotoba\\kotoba\\references. On macOS and Linux '
              'the exact path is the one printed above — no guessing needed. '
              'You do not create or rename folders by hand. If you do drop a '
              'folder in yourself, its name must be native-target, e.g. '
              'ru-de, with two codes the language picker lists.\n\n'
              '2. COPY FROM A BUILT-IN PAIR. This is the important step. The '
              'built-in folders sit next to yours in references/. Copy the '
              'matching file from one of them and adapt it; never write a '
              'tiny prompt from scratch. If no single built-in pair matches, '
              'use two templates: from a pair with your native language take '
              'everything the USER reads (intro, approval words, topic '
              'questions, scene descriptions, free-chat chips); from a pair '
              'with your target language take everything the learner '
              'PRACTISES (topic targets, roleplay chips, model replies). '
              'For Russian spoken and German learned, that means ru-en for '
              'the Russian side and en-de for the German side.\n\n'
              '3. THE ONE RULE: instructions for the model are ALWAYS in '
              'ENGLISH, whatever the pair. The model understands English '
              'best; it is told "reply in German" rather than being '
              'instructed in German. Text the user reads or types is in the '
              'language you speak; text the learner practises is in the '
              'language being learned. Never a third language.\n\n'
              '4. WHAT TO COPY, in each file:\n'
              '   master.md — the system prompt. Keep its full structure: '
              'identity, {level}, CRITICAL RULES, a language-quality section '
              'with REAL false friends and grammar traps for the target, '
              'STYLE, QUESTIONS, BAD/GOOD examples, the small-words quirk, '
              '{personality}. Change every language name and example.\n'
              '   suggest.md — reply chips; the BAD/GOOD examples and all '
              'output lines must be in the target language.\n'
              '   translate.md — "Translate each <target> portion ... into '
              '<native>", always target to native, with WRONG/RIGHT examples.\n'
              '   explain.md — two worked examples and one line per chunk: '
              'CHUNK - meaning; role. Output in your native language.\n'
              '   correct.md — JSON-only proofreader; one explanation per '
              'mistake, in your native language; native-only messages are '
              'never mistakes and are never translated.\n'
              '   roleplay.json, tool-prompts.json, user-voice.json, '
              'checks.json, topics.jsonl, scenarios.jsonl — copy the whole '
              'structure, then translate all user-facing values. Keep '
              '{msg}, {setting}, {llm_role}, {user_role}, {level}, '
              '{message} placeholders.\n'
              '   levels.json — optional, but copy a built-in one and '
              'change it: level rules must name YOUR native and target '
              'languages, or the model will follow the wrong pair.\n'
              'Replace the WHOLE file: a leftover "TODO: this file has not '
              'been written yet." marker means the app ignores that file and '
              'falls back to the built-in English → Japanese text.\n\n'
              '5. Lookup. With no dictionary, taps use the translation API or '
              'the local LLM — choose in AI Settings → Word lookup. For fully '
              'offline taps, drop a Yomitan v3 .zip into a dictionaries '
              'subfolder inside your pair folder. The zip must have index.json '
              'at its ROOT and term_bank_N.json beside it; headwords must be '
              'in the language you are learning, glosses in the language you '
              'speak. A present zip wins over the API/LLM choice — remove it '
              'to go back to online lookup. Replacing a zip? Give it a new '
              'filename, or delete the old .db in the app data dictionaries '
              'folder, or the cached import is reused. A translation_seed.json '
              'in the pair folder (same format as built-in API pairs) supplies '
              'curated answers for function words.\n\n'
              '6. Select the pair again here after the files are written. '
              'A chat keeps the pair it was created with.\n\n'
              'DO NOT: write the model instructions in a language other than '
              'English; leave the built-in pair\'s language in an example; '
              'put the dictionary zip in a nested folder; edit the app\'s '
              'code or rebuild it; reuse a dictionary zip filename when '
              'replacing it.\n\n'
              'The full guide, with a worked Russian → German example and a '
              'file-by-file checklist, is docs/CUSTOM_LANGUAGE_PAIRS.md on '
              'the project page.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant, height: 1.45),
            ),
          ),
      ],
    ),
  );
}

/// A searchable list of languages. [allowed] bounds the choices (built-in
/// sections pass only the languages that occur in shipped pairs); [exclude]
/// additionally removes the other axis, so the two cannot be the same.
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
