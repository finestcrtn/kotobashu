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

  /// Seeded on first launch: **none**.
  ///
  /// This used to be three OpenRouter accounts with live keys baked into the
  /// source. That is a release blocker, not a style problem: anyone who clones
  /// the repository has the keys, and the first person to abuse one has them
  /// revoked for everyone. `AGENTS.MD` already said no secrets in the repo, and
  /// it was true of the tree and false of this file.
  ///
  /// Shipping zero providers is also the honest default. A user who wants cloud
  /// AI pastes their own key; a user who does not is served perfectly well by
  /// the local model, which is the point of this app. The alternative — seeding
  /// a key we paid for — hands every downloader free access to it.
  // Must be a fresh mutable list: `load()` assigns this on first run, and the
  // very next `add()` would otherwise hit an UnmodifiableListMixin and crash
  // when adding the first provider.
  static List<LlmProvider> get _defaultProviders => <LlmProvider>[];

  /// Load providers from config.json. Seeds with none on first run.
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
      }
      // An absent or empty `providers` key leaves the list empty on purpose. It
      // used to re-seed the hardcoded keys here, which meant deleting them from
      // the picker did nothing: they came straight back on the next launch.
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
