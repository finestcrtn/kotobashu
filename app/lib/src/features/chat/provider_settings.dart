import 'package:flutter/material.dart';
import 'app_toast.dart';
import 'package:flutter/services.dart';
import '../../core/llm/llm_provider.dart';
import '../../core/llm/provider_store.dart';

/// Settings page for managing LLM providers.
class ProviderSettingsPage extends StatefulWidget {
  const ProviderSettingsPage({super.key, required this.store});
  final ProviderStore store;

  @override
  State<ProviderSettingsPage> createState() => _ProviderSettingsPageState();
}

class _ProviderSettingsPageState extends State<ProviderSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final providers = widget.store.providers;
    final activeId = widget.store.activeProvider?.id;

    return Scaffold(
      appBar: AppBar(
        title: const Text('LLM Providers'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: () => _addProvider(context),
          ),
        ],
      ),
      body: providers.isEmpty
          ? const Center(child: Text('No providers configured.\nTap + to add one.'))
          : ListView.builder(
              itemCount: providers.length,
              itemBuilder: (context, i) {
                final p = providers[i];
                final isActive = p.id == activeId;
                return ListTile(
                  leading: Icon(
                    isActive ? Icons.check_circle : Icons.circle_outlined,
                    color: isActive ? Theme.of(context).colorScheme.primary : null,
                  ),
                  title: Text(p.name),
                  subtitle: Text('${p.models.length} model(s) · ${p.apiFormat.name}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit),
                        onPressed: () => _editProvider(context, p),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete),
                        onPressed: () => _removeProvider(p),
                      ),
                    ],
                  ),
                  onTap: () => _setActive(p),
                );
              },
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
      setState(() {});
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
      setState(() {});
    }
  }

  Future<void> _removeProvider(LlmProvider provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${provider.name}?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.store.remove(provider.id);
      setState(() {});
    }
  }

  Future<void> _setActive(LlmProvider provider) async {
    await widget.store.setActive(provider.id);
    setState(() {});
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
  late TextEditingController _modelCtrl;
  ApiFormat _apiFormat = ApiFormat.chatCompletions;
  List<String> _models = [];
  String? _activeModel;
  bool _isEdit = false;

  @override
  void initState() {
    super.initState();
    _isEdit = widget.provider != null;
    final p = widget.provider;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _urlCtrl = TextEditingController(text: p?.baseUrl ?? '');
    _keyCtrl = TextEditingController(text: p?.apiKey ?? '');
    _modelCtrl = TextEditingController();
    _apiFormat = p?.apiFormat ?? ApiFormat.chatCompletions;
    _models = List.from(p?.models ?? []);
    _activeModel = p?.activeModel;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit Provider' : 'Add Provider'),
        actions: [
          TextButton(
            onPressed: _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. DeepSeek, OpenRouter, OpenAI',
              ),
              validator: (v) => v?.isEmpty == true ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'Base URL',
                hintText: 'e.g. https://openrouter.ai/api/v1',
              ),
              validator: (v) => v?.isEmpty == true ? 'Required' : null,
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
              value: _apiFormat,
              decoration: const InputDecoration(labelText: 'API Format'),
              items: const [
                DropdownMenuItem(value: ApiFormat.chatCompletions, child: Text('Chat Completions (/chat/completions)')),
                DropdownMenuItem(value: ApiFormat.anthropic, child: Text('Anthropic Messages (/v1/messages)')),
                DropdownMenuItem(value: ApiFormat.responses, child: Text('Responses (/responses)')),
              ],
              onChanged: (v) => setState(() => _apiFormat = v ?? _apiFormat),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Text('Models', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: _addModel,
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_models.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('No models added. Tap + to add one.', style: TextStyle(color: Colors.grey)),
              ),
            for (var i = 0; i < _models.length; i++)
              Card(
                child: ListTile(
                  leading: Radio<String>(
                    value: _models[i],
                    groupValue: _activeModel,
                    onChanged: (v) => setState(() => _activeModel = v),
                  ),
                  title: Text(_models[i], style: const TextStyle(fontSize: 13)),
                  trailing: IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() {
                      if (_activeModel == _models[i]) _activeModel = _models.isNotEmpty ? _models[0] : null;
                      _models.removeAt(i);
                    }),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _addModel() {
    final text = _modelCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _models.add(text);
      _activeModel ??= text;
      _modelCtrl.clear();
    });
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    if (_models.isEmpty) {
      showAppToast(context, 'Add at least one model.',
          icon: Icons.error_outline_rounded);
      return;
    }
    final provider = LlmProvider(
      id: widget.provider?.id ?? 'prov_${DateTime.now().millisecondsSinceEpoch}',
      name: _nameCtrl.text.trim(),
      baseUrl: _urlCtrl.text.trim(),
      apiKey: _keyCtrl.text.trim(),
      apiFormat: _apiFormat,
      models: _models,
      activeModel: _activeModel ?? _models.first,
      isActive: widget.provider?.isActive ?? false,
    );
    Navigator.pop(context, provider);
  }
}
