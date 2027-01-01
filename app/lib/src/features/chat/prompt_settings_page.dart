import 'package:flutter/material.dart';

import '../../core/prompts/prompt_system.dart';
import '../../core/stt/language_pair.dart';
import '../../core/theme/app_theme.dart';

/// Settings → Prompts.
///
/// Users edit the effective prompt/injection text (starting from the current
/// value, never blank), Reset restores the default shipped in code, and custom
/// injections can be created for all pairs / the active target / the active
/// native language and attached to any prompt.
class PromptSettingsPage extends StatefulWidget {
  const PromptSettingsPage({
    super.key,
    required this.manager,
    required this.pair,
  });

  final PromptManager manager;
  final LanguagePair pair;

  @override
  State<PromptSettingsPage> createState() => _PromptSettingsPageState();
}

class _PromptSettingsPageState extends State<PromptSettingsPage> {
  PromptManager get _m => widget.manager;
  LanguagePair get _pair => widget.pair;

  @override
  void initState() {
    super.initState();
    _m.addListener(_onChanged);
  }

  @override
  void dispose() {
    _m.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  String _categoryLabel(PromptCategory c) => switch (c) {
    PromptCategory.speak => 'Speak',
    PromptCategory.textTutor => 'TextTutor',
    PromptCategory.customDrill => 'CustomDrill',
  };

  Future<void> _editPrompt(PromptId id) async {
    final def = _m.def(id);
    final textCtrl = TextEditingController(text: _m.promptText(id));
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final allIds = _m.promptInjectionIds(id);
          final applicable = <PromptInjection>[];
          for (final injId in allIds) {
            final inj = _m.injectionById(injId);
            if (inj != null && inj.appliesTo(_pair)) applicable.add(inj);
          }
          return AlertDialog(
            key: ValueKey('edit-prompt-$id'),
            scrollable: true,
            title: Text('Edit ${def.title}'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_m.isPromptTextCustomized(id))
                      const Padding(
                        padding: EdgeInsets.only(bottom: 6),
                        child: Text('Custom prompt (Reset restores the shipped default).'),
                      ),
                    TextField(
                      key: ValueKey('prompt-text-field-${id.name}'),
                      controller: textCtrl,
                      minLines: 4,
                      maxLines: 14,
                      decoration: const InputDecoration(
                        labelText: 'Prompt text',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Injections attached for ${LanguagePair.nameOf(_pair.native_)} → ${LanguagePair.nameOf(_pair.target)}',
                            style: Theme.of(ctx).textTheme.titleSmall,
                          ),
                        ),
                        TextButton.icon(
                          key: ValueKey('add-injections-${id.name}'),
                          onPressed: () async {
                            await _addInjectionsDialog(id);
                            if (ctx.mounted && mounted) setS(() {});
                          },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add injections'),
                        ),
                      ],
                    ),
                    if (applicable.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'No injections attached for this pair.',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      )
                    else
                      for (final inj in applicable)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(inj.name),
                          subtitle: Text(
                            inj.text.trim().replaceAll('\n', ' '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            key: ValueKey('remove-${id.name}-${inj.id}'),
                            tooltip: 'Remove from this prompt',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () async {
                              await _m.removeInjectionFromPrompt(id, inj.id);
                              setS(() {});
                            },
                          ),
                        ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                key: ValueKey('reset-prompt-${id.name}'),
                onPressed: () async {
                  await _m.resetPrompt(id);
                  textCtrl.text = _m.promptText(id);
                  setS(() {});
                },
                child: const Text('Reset to default'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: ValueKey('save-prompt-${id.name}'),
                onPressed: () async {
                  await _m.setPromptText(id, textCtrl.text.trim());
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _addInjectionsDialog(PromptId id) async {
    final attached = _m.promptInjectionIds(id).toSet();
    final available = _m
        .attachableInjections(_pair)
        .where((i) => !attached.contains(i.id))
        .toList();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: ValueKey('add-injections-dialog-${id.name}'),
        scrollable: true,
        title: const Text('Add injections'),
        content: SizedBox(
          width: 460,
          child: available.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('All injections for this pair are already attached.'),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final inj in available)
                          ListTile(
                        key: ValueKey('add-inj-${id.name}-${inj.id}'),
                        dense: true,
                        title: Text(inj.name),
                        subtitle: Text(
                          '${inj.scopeLabel()} · ${inj.text.trim().replaceAll('\n', ' ')}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () async {
                          await _m.addInjectionToPrompt(id, inj.id);
                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                            trailing: IconButton(
                              tooltip: 'Attach',
                              icon: const Icon(Icons.add_circle_outline),
                              onPressed: () async {
                                await _m.addInjectionToPrompt(id, inj.id);
                                if (ctx.mounted) Navigator.pop(ctx);
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _editInjection(PromptInjection inj) async {
    final isBuiltIn = inj.builtIn;
    final nameCtrl = TextEditingController(text: inj.name);
    final textCtrl = TextEditingController(text: _m.injectionText(inj.id));
    var scope = inj.scope;
    String? language = inj.language;
    await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          key: ValueKey('edit-injection-${inj.id}'),
          scrollable: true,
          title: Text('Edit ${inj.name}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!isBuiltIn)
                    TextField(
                      key: ValueKey('injection-name-${inj.id}'),
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  if (!isBuiltIn) const SizedBox(height: 10),
                  if (isBuiltIn)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        inj.scopeLabel(),
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    )
                  else ...[
                    Text('Applies to', style: Theme.of(ctx).textTheme.labelLarge),
                    RadioListTile<InjectionScope>(
                      key: ValueKey('injection-scope-common'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('All language pairs'),
                      value: InjectionScope.common,
                      groupValue: scope,
                      onChanged: (v) => setS(() => scope = v ?? scope),
                    ),
                    RadioListTile<InjectionScope>(
                      key: ValueKey('injection-scope-target'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Target language: ${LanguagePair.nameOf(_pair.target)}',
                      ),
                      value: InjectionScope.targetLanguage,
                      groupValue: scope,
                      onChanged: (v) => setS(() {
                        scope = v ?? scope;
                        language = _pair.target;
                      }),
                    ),
                    RadioListTile<InjectionScope>(
                      key: ValueKey('injection-scope-native'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Native language: ${LanguagePair.nameOf(_pair.native_)}',
                      ),
                      value: InjectionScope.nativeLanguage,
                      groupValue: scope,
                      onChanged: (v) => setS(() {
                        scope = v ?? scope;
                        language = _pair.native_;
                      }),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (isBuiltIn && _m.isInjectionTextCustomized(inj.id))
                    const Padding(
                      padding: EdgeInsets.only(bottom: 6),
                      child: Text('Custom text (Reset restores the shipped default).'),
                    ),
                  TextField(
                    key: ValueKey('injection-text-${inj.id}'),
                    controller: textCtrl,
                    minLines: 3,
                    maxLines: 12,
                    decoration: const InputDecoration(
                      labelText: 'Injection text',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (isBuiltIn)
              TextButton(
                key: ValueKey('reset-injection-${inj.id}'),
                onPressed: () async {
                  await _m.resetInjection(inj.id);
                  if (ctx.mounted && mounted) {
                    textCtrl.text = _m.injectionText(inj.id);
                    Navigator.pop(ctx);
                  }
                },
                child: const Text('Reset to default'),
              ),
            if (!isBuiltIn)
              TextButton(
                key: ValueKey('delete-injection-${inj.id}'),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(ctx).colorScheme.error,
                ),
                onPressed: () async {
                  await _m.deleteCustomInjection(inj.id);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Delete'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: ValueKey('save-injection-${inj.id}'),
              onPressed: () async {
                final text = textCtrl.text.trim();
                if (isBuiltIn) {
                  await _m.setInjectionText(inj.id, text);
                } else {
                  final name = nameCtrl.text.trim();
                  if (name.isEmpty || text.isEmpty) return;
                  await _m.updateCustomInjection(
                    id: inj.id,
                    name: name,
                    text: text,
                    scope: scope,
                    language: scope == InjectionScope.common
                        ? null
                        : (language ?? _pair.target),
                  );
                }
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _newInjection() async {
    final nameCtrl = TextEditingController();
    final textCtrl = TextEditingController();
    var scope = InjectionScope.common;
    String language = _pair.target;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          key: const ValueKey('new-injection-dialog'),
          scrollable: true,
          title: const Text('New injection'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('new-injection-name'),
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text('Where it applies', style: Theme.of(ctx).textTheme.labelLarge),
                  RadioListTile<InjectionScope>(
                    key: const ValueKey('new-injection-scope-common'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('All language pairs'),
                    value: InjectionScope.common,
                    groupValue: scope,
                    onChanged: (v) => setS(() => scope = v ?? scope),
                  ),
                  RadioListTile<InjectionScope>(
                    key: const ValueKey('new-injection-scope-target'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Target language: ${LanguagePair.nameOf(_pair.target)}',
                    ),
                    value: InjectionScope.targetLanguage,
                    groupValue: scope,
                    onChanged: (v) => setS(() {
                      scope = v ?? scope;
                      language = _pair.target;
                    }),
                  ),
                  RadioListTile<InjectionScope>(
                    key: const ValueKey('new-injection-scope-native'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Native language: ${LanguagePair.nameOf(_pair.native_)}',
                    ),
                    value: InjectionScope.nativeLanguage,
                    groupValue: scope,
                    onChanged: (v) => setS(() {
                      scope = v ?? scope;
                      language = _pair.native_;
                    }),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('new-injection-text'),
                    controller: textCtrl,
                    minLines: 3,
                    maxLines: 10,
                    decoration: const InputDecoration(
                      labelText: 'Injection text',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const ValueKey('save-new-injection'),
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final text = textCtrl.text.trim();
                if (name.isEmpty || text.isEmpty) return;
                await _m.createCustomInjection(
                  name: name,
                  text: text,
                  scope: scope,
                  language: scope == InjectionScope.common ? null : language,
                );
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final prompts = PromptRegistry.prompts.values.toList();
    final injections = _m.attachableInjections(_pair);
    final commonInjections = injections
        .where((i) => i.scope == InjectionScope.common)
        .toList();
    final targetInjections = injections
        .where((i) =>
            i.scope == InjectionScope.targetLanguage &&
            i.language == _pair.target)
        .toList();
    final nativeInjections = injections
        .where((i) =>
            i.scope == InjectionScope.nativeLanguage &&
            i.language == _pair.native_)
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Prompts')),
      body: SettingsPageFrame(
        maxWidth: 900,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Active pair: ${LanguagePair.nameOf(_pair.native_)} → ${LanguagePair.nameOf(_pair.target)}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Prompts are universal for every language pair. Language-specific '
                      'injections below are visible only when their language is the '
                      'active target or native language. Edit starts from the current '
                      'text; Reset restores the default shipped with this app version.',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _sectionTitle('Base prompts', cs),
            for (final cat in PromptCategory.values) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  _categoryLabel(cat),
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                ),
              ),
              for (final p in prompts.where((p) => p.category == cat))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                  key: ValueKey('prompt-row-${p.id.name}'),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    title: Row(
                      children: [
                        Expanded(child: Text(p.title)),
                        if (_m.isPromptTextCustomized(p.id) ||
                            _m.isPromptInjectionsCustomized(p.id))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.tertiaryContainer,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Custom',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: cs.onTertiaryContainer),
                            ),
                          ),
                      ],
                    ),
                    subtitle: Text(
                      p.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_m.isPromptTextCustomized(p.id) ||
                            _m.isPromptInjectionsCustomized(p.id))
                          IconButton(
                            key: ValueKey('prompt-reset-${p.id.name}'),
                            tooltip: 'Reset to default',
                            icon: const Icon(Icons.restart_alt, size: 20),
                            onPressed: () => _m.resetPrompt(p.id),
                          ),
                        IconButton(
                          key: ValueKey('prompt-edit-${p.id.name}'),
                          tooltip: 'Edit',
                          icon: const Icon(Icons.edit_outlined, size: 20),
                          onPressed: () => _editPrompt(p.id),
                        ),
                      ],
                    ),
                  ),
                  ),
                ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(child: _sectionTitle('Injections', cs)),
                FilledButton.tonalIcon(
                  key: const ValueKey('new-injection-button'),
                  onPressed: _newInjection,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New injection'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _injectionSection(
              title: 'Common — all language pairs',
              keyName: 'common',
              items: commonInjections,
              cs: cs,
            ),
            if (targetInjections.isNotEmpty)
              _injectionSection(
                title: '${LanguagePair.nameOf(_pair.target)} only',
                keyName: 'target',
                items: targetInjections,
                cs: cs,
              ),
            if (nativeInjections.isNotEmpty)
              _injectionSection(
                title: '${LanguagePair.nameOf(_pair.native_)} only',
                keyName: 'native',
                items: nativeInjections,
                cs: cs,
              ),
          ],
        ),
      ),
    );
  }

  Widget _injectionSection({
    required String title,
    required String keyName,
    required List<PromptInjection> items,
    required ColorScheme cs,
  }) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
            child: Text(
              title,
              key: ValueKey('injections-section-$keyName'),
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
            ),
          ),
          for (final inj in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _injectionCard(inj, cs),
            ),
        ],
      ),
    );
  }

  Widget _injectionCard(PromptInjection inj, ColorScheme cs) => Card(
        key: ValueKey('injection-row-${inj.id}'),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          title: Row(
            children: [
              Expanded(child: Text(inj.name)),
              if (!inj.builtIn)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Custom',
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: cs.onSecondaryContainer),
                    ),
                  ),
                )
              else if (_m.isInjectionTextCustomized(inj.id))
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: cs.tertiaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Custom',
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: cs.onTertiaryContainer),
                    ),
                  ),
                ),
            ],
          ),
          subtitle: Text(
            '${inj.scopeLabel()}\n${inj.text.trim().replaceAll('\n', ' ')}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          isThreeLine: true,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (inj.builtIn && _m.isInjectionTextCustomized(inj.id))
                IconButton(
                  key: ValueKey('injection-reset-${inj.id}'),
                  tooltip: 'Reset to default',
                  icon: const Icon(Icons.restart_alt, size: 20),
                  onPressed: () => _m.resetInjection(inj.id),
                ),
              IconButton(
                key: ValueKey('injection-edit-${inj.id}'),
                tooltip: 'Edit',
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: () => _editInjection(inj),
              ),
              if (!inj.builtIn)
                IconButton(
                  key: ValueKey('injection-delete-${inj.id}'),
                  tooltip: 'Delete injection',
                  icon: Icon(Icons.delete_outline, color: cs.error),
                  onPressed: () => _m.deleteCustomInjection(inj.id),
                ),
            ],
          ),
        ),
      );

  Widget _sectionTitle(String text, ColorScheme cs) => Row(
    children: [
      Icon(Icons.tune_rounded, size: 18, color: cs.primary),
      const SizedBox(width: 8),
      Text(
        text,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
    ],
  );
}
