import 'dart:io';
import 'dart:convert';

import 'llm_provider.dart';
import '../debug/debug_log.dart';

/// Persists LLM provider configurations to config.json.
class ProviderStore {
  ProviderStore(this._configPath);

  final String _configPath;
  List<LlmProvider> _providers = [];

  List<LlmProvider> get providers => List.unmodifiable(_providers);

  /// The currently active provider (or null).
  LlmProvider? get activeProvider => _providers.where((p) => p.isActive).firstOrNull;

  /// Default providers pre-configured on first launch (3 OpenRouter keys).
  static List<LlmProvider> get _defaultProviders => [
    LlmProvider(
      id: 'openrouter_1',
      name: 'OpenRouter #1',
      baseUrl: 'https://openrouter.ai/api/v1',
      apiKey: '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',
      apiFormat: ApiFormat.chatCompletions,
      models: ['poolside/laguna-s-2.1:free'],
      activeModel: 'poolside/laguna-s-2.1:free',
      isActive: true,
    ),
    LlmProvider(
      id: 'openrouter_2',
      name: 'OpenRouter #2',
      baseUrl: 'https://openrouter.ai/api/v1',
      apiKey: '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',
      apiFormat: ApiFormat.chatCompletions,
      models: ['poolside/laguna-s-2.1:free'],
      activeModel: 'poolside/laguna-s-2.1:free',
      isActive: false,
    ),
    LlmProvider(
      id: 'openrouter_3',
      name: 'OpenRouter #3',
      baseUrl: 'https://openrouter.ai/api/v1',
      apiKey: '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',
      apiFormat: ApiFormat.chatCompletions,
      models: ['poolside/laguna-s-2.1:free'],
      activeModel: 'poolside/laguna-s-2.1:free',
      isActive: false,
    ),
  ];

  /// Load providers from config.json. Seeds with default OpenRouter providers on first run.
  Future<void> load() async {
    try {
      final file = File(_configPath);
      if (!await file.exists()) {
        _providers = _defaultProviders;
        await save();
        return;
      }
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final list = raw['providers'] as List<dynamic>?;
      if (list != null && list.isNotEmpty) {
        _providers = list.map((e) => LlmProvider.fromJson(e as Map<String, dynamic>)).toList();
      } else {
        _providers = _defaultProviders;
        await save();
      }
    } catch (e) {
      DebugLog.log('PROVIDER-STORE', 'load error: $e');
      _providers = _defaultProviders;
    }
  }

  /// Get all providers with the same base URL as the active one (for rotation).
  List<LlmProvider> get rotationCandidates {
    final active = activeProvider;
    if (active == null) return _providers;
    return _providers.where((p) => p.baseUrl == active.baseUrl).toList();
  }

  /// Rotate to the next provider with the same base URL (synchronous).
  /// Returns the new active provider, or null if no rotation possible.
  LlmProvider? rotateSync() {
    final candidates = rotationCandidates;
    if (candidates.length < 2) return null;
    final activeIdx = candidates.indexWhere((p) => p.isActive);
    final nextIdx = (activeIdx + 1) % candidates.length;
    for (final p in _providers) {
      p.isActive = (p.id == candidates[nextIdx].id);
    }
    // Fire-and-forget save (rotation is time-critical, don't block).
    save();
    DebugLog.log('PROVIDER-STORE', 'rotated to ${candidates[nextIdx].name}');
    return candidates[nextIdx];
  }

  /// Save providers to config.json (merge-safe with other config keys).
  Future<void> save() async {
    try {
      final file = File(_configPath);
      Map<String, dynamic> raw = {};
      if (await file.exists()) {
        raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      }
      raw['providers'] = _providers.map((p) => p.toJson()).toList();
      final tmp = File('$_configPath.tmp');
      await tmp.writeAsString(jsonEncode(raw), flush: true);
      await tmp.rename(_configPath);
      DebugLog.log('PROVIDER-STORE', 'saved ${_providers.length} providers');
    } catch (e) {
      DebugLog.log('PROVIDER-STORE', 'save error: $e');
    }
  }

  /// Add a new provider.
  Future<void> add(LlmProvider provider) async {
    _providers.add(provider);
    await save();
  }

  /// Update an existing provider by id.
  Future<void> update(LlmProvider provider) async {
    final idx = _providers.indexWhere((p) => p.id == provider.id);
    if (idx >= 0) _providers[idx] = provider;
    await save();
  }

  /// Remove a provider by id.
  Future<void> remove(String id) async {
    _providers.removeWhere((p) => p.id == id);
    await save();
  }

  /// Set a provider as active (all others become inactive).
  Future<void> setActive(String id) async {
    for (final p in _providers) {
      p.isActive = (p.id == id);
    }
    await save();
  }
}
