import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'app_toast.dart';
import '../../core/llm/llm_provider.dart';
import '../../core/llm/provider_store.dart';

/// Standalone online-provider page. The main app normally reaches this content
/// through [LlmSettingsPage], which embeds [ProviderSettingsBody] under its
/// Local/Online switch; this thin wrapper stays for direct callers.
class ProviderSettingsPage extends StatefulWidget {
  const ProviderSettingsPage({super.key, required this.store});
  final ProviderStore store;

  @override
  State<ProviderSettingsPage> createState() => _ProviderSettingsPageState();
}

class _ProviderSettingsPageState extends State<ProviderSettingsPage> {
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('LLM Providers')),
        body: ProviderSettingsBody(store: widget.store),
      );
}

/// The provider list with no Scaffold of its own, so the LLM settings hub can
/// show it inline. [onChanged] fires after every edit so the hub can refresh
/// its "provider configured" state without leaving the page.
class ProviderSettingsBody extends StatefulWidget {
  const ProviderSettingsBody({
    super.key,
    required this.store,
    this.onChanged,
  });

  final ProviderStore store;
  final VoidCallback? onChanged;

  @override
  State<ProviderSettingsBody> createState() => _ProviderSettingsBodyState();
}

class _ProviderSettingsBodyState extends State<ProviderSettingsBody> {
  void _changed() {
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final providers = widget.store.providers;
    final activeId = widget.store.activeProvider?.id;
    final cs = Theme.of(context).colorScheme;

    return SettingsPageFrame(
      maxWidth: 920,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        children: [
          Row(
            children: [
              Icon(Icons.cloud_outlined, size: 36, color: cs.primary),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Online providers',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('add-provider-button'),
                onPressed: () => _addProvider(context),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add provider'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (providers.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('No providers configured.')),
            )
          else
            for (final p in providers)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                leading: Icon(
                  p.id == activeId ? Icons.check_circle : Icons.circle_outlined,
                  color: p.id == activeId ? cs.primary : null,
                ),
                title: Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${p.models.length} model(s) · ${p.apiFormat.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Edit ${p.name}',
                      icon: const Icon(Icons.edit),
                      onPressed: () => _editProvider(context, p),
                    ),
                    IconButton(
                      tooltip: 'Remove ${p.name}',
                      icon: const Icon(Icons.delete),
                      onPressed: () => _removeProvider(p),
                    ),
                  ],
                ),
                onTap: () => _setActive(p),
              ),
        ],
      ),
    );
  }

  Future<void> _addProvider(BuildContext context) async {
    final result = await Navigator.push<LlmProvider>(
      context,
      MaterialPageRoute(builder: (_) => ProviderEditPage()),
    );
    if (result != null) {
      await widget.store.add(result);
      _changed();
    }
  }

  Future<void> _editProvider(BuildContext context, LlmProvider provider) async {
    final result = await Navigator.push<LlmProvider>(
      context,
      MaterialPageRoute(builder: (_) => ProviderEditPage(provider: provider)),
    );
    if (result != null) {
      result.isActive = provider.isActive;
      await widget.store.update(result);
      _changed();
    }
  }

  Future<void> _removeProvider(LlmProvider provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${provider.name}?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.store.remove(provider.id);
      _changed();
    }
  }

  Future<void> _setActive(LlmProvider provider) async {
    await widget.store.setActive(provider.id);
    _changed();
  }
}

/// Add/edit a single provider.
class ProviderEditPage extends StatefulWidget {
  const ProviderEditPage({super.key, this.provider});
  final LlmProvider? provider;

  @override
  State<ProviderEditPage> createState() => _ProviderEditPageState();
}

class _ProviderEditPageState extends State<ProviderEditPage> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameCtrl;
  late TextEditingController _urlCtrl;
  late TextEditingController _keyCtrl;
  ApiFormat _apiFormat = ApiFormat.chatCompletions;

  /// One text field per model — exactly like the other fields on this page.
  /// A new provider starts with ONE empty field (the first model); + appends
  /// more. No hidden controller, so typing into a field always reaches _save.
  final List<TextEditingController> _modelCtrls = [];

  /// Which field is the active model, tracked by INDEX (not by text) so
  /// renaming a model does not silently lose the selection.
  int _activeModelIndex = 0;
  bool _isEdit = false;

  @override
  void initState() {
    super.initState();
    _isEdit = widget.provider != null;
    final p = widget.provider;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _urlCtrl = TextEditingController(text: p?.baseUrl ?? '');
    _keyCtrl = TextEditingController(text: p?.apiKey ?? '');
    _apiFormat = p?.apiFormat ?? ApiFormat.chatCompletions;
    for (final m in p?.models ?? const <String>[]) {
      _modelCtrls.add(TextEditingController(text: m));
    }
    // The first model needs no '+' tap: always have at least one editable field.
    if (_modelCtrls.isEmpty) _modelCtrls.add(TextEditingController());
    final active = p?.activeModel;
    if (active != null && active.isNotEmpty) {
      final idx = _modelCtrls.indexWhere((c) => c.text == active);
      _activeModelIndex = idx >= 0 ? idx : 0;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    for (final c in _modelCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Provider' : 'Add Provider'),
        actions: [TextButton(onPressed: _save, child: const Text('Save'))],
      ),
      body: SettingsPageFrame(
        maxWidth: 720,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            children: [
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. DeepSeek, OpenRouter, OpenAI',
                ),
                validator: (v) => v?.trim().isEmpty == true ? 'Required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Base URL',
                  hintText: 'e.g. https://openrouter.ai/api/v1',
                ),
                validator: (v) => v?.trim().isEmpty == true ? 'Required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _keyCtrl,
                decoration: const InputDecoration(
                  labelText: 'API Key',
                  hintText: 'sk-...',
                ),
                obscureText: true,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ApiFormat>(
                initialValue: _apiFormat,
                decoration: const InputDecoration(labelText: 'API Format'),
                items: const [
                  DropdownMenuItem(
                    value: ApiFormat.chatCompletions,
                    child: Text(
                      'Chat Completions (/chat/completions)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: ApiFormat.anthropic,
                    child: Text(
                      'Anthropic Messages (/v1/messages)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  DropdownMenuItem(
                    value: ApiFormat.responses,
                    child: Text(
                      'Responses (/responses)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                isExpanded: true,
                onChanged: (v) => setState(() => _apiFormat = v ?? _apiFormat),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text(
                    'Models',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  // Adds one more empty model field. The first one is already on
                  // screen, so this is only needed for a SECOND model onward.
                  IconButton(
                    key: const ValueKey('add-model-button'),
                    tooltip: 'Add another model',
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: _addModelField,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              RadioGroup<int>(
                groupValue: _activeModelIndex,
                onChanged: (v) {
                  if (v != null) setState(() => _activeModelIndex = v);
                },
                child: Column(
                  children: [
                    for (var i = 0; i < _modelCtrls.length; i++)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Radio<int>(value: i),
                          Expanded(
                            child: TextFormField(
                              controller: _modelCtrls[i],
                              decoration: InputDecoration(
                                labelText: i == 0 ? 'Model' : 'Model ${i + 1}',
                                hintText: 'e.g. gpt-4o-mini',
                              ),
                              // Only the first field is required — that is the
                              // model a provider must have. Extra fields may be
                              // left blank and are ignored on save.
                              validator: i == 0
                                  ? (v) => v?.trim().isEmpty == true
                                        ? 'Add at least one model'
                                        : null
                                  : null,
                            ),
                          ),
                          // Keep at least one field. The delete icon is only shown
                          // for the second field onward so the required first one
                          // stays.
                          if (i > 0)
                            IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              tooltip: 'Remove model',
                              onPressed: () => _removeModelField(i),
                            )
                          else
                            const SizedBox(width: 48),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Append a new, empty model field. + is only for additional models; the
  /// first field is already present without tapping it.
  void _addModelField() {
    setState(() {
      _modelCtrls.add(TextEditingController());
    });
  }

  /// Remove field [i]. Never remove the last one, and keep the active selection
  /// pointing at a field that still exists.
  void _removeModelField(int i) {
    if (_modelCtrls.length <= 1) return;
    final removed = _modelCtrls.removeAt(i);
    // The field's widget is rebuilt away in the same frame; dispose after the
    // rebuild so no live TextFormField still reads a disposed controller.
    WidgetsBinding.instance.addPostFrameCallback((_) => removed.dispose());
    setState(() {
      if (_activeModelIndex == i) {
        _activeModelIndex = 0;
      } else if (_activeModelIndex > i) {
        _activeModelIndex--;
      }
    });
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    // Extra blank fields are ignored; only non-empty names become models.
    final models = <String>[];
    for (final c in _modelCtrls) {
      final name = c.text.trim();
      if (name.isNotEmpty) models.add(name);
    }
    if (models.isEmpty) {
      showAppToast(
        context,
        'Add at least one model.',
        icon: Icons.error_outline_rounded,
      );
      return;
    }
    // The active model is whichever field was selected. If that field was left
    // blank, fall back to the first real model so a provider is never saved
    // with an activeModel that is not in its own list.
    final activeName = _modelCtrls[_activeModelIndex].text.trim();
    final active = models.contains(activeName) ? activeName : models.first;
    final provider = LlmProvider(
      id:
          widget.provider?.id ??
          'prov_${DateTime.now().millisecondsSinceEpoch}',
      name: _nameCtrl.text.trim(),
      baseUrl: _urlCtrl.text.trim(),
      apiKey: _keyCtrl.text.trim(),
      apiFormat: _apiFormat,
      models: models,
      activeModel: active,
      isActive: widget.provider?.isActive ?? false,
    );
    Navigator.pop(context, provider);
  }
}
