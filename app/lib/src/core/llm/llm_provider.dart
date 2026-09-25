import 'dart:convert';

/// Supported API formats for LLM providers.
enum ApiFormat {
  chatCompletions,  // POST /chat/completions (OpenAI-compatible)
  anthropic,        // POST /v1/messages (Anthropic Messages)
  responses,        // POST /responses (OpenAI Responses API)
}

/// A configured LLM provider (e.g. OpenRouter, OpenAI, local).
class LlmProvider {
  LlmProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    this.apiFormat = ApiFormat.chatCompletions,
    this.models = const [],
    this.activeModel = '',
    this.isActive = false,
  });

  final String id;
  String name;
  String baseUrl;
  String apiKey;
  ApiFormat apiFormat;
  List<String> models;
  String activeModel;
  bool isActive;

  /// Full URL for chat completions endpoint.
  String get chatUrl {
    switch (apiFormat) {
      case ApiFormat.chatCompletions:
        return '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/chat/completions';
      case ApiFormat.anthropic:
        return '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/v1/messages';
      case ApiFormat.responses:
        return '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/responses';
    }
  }

  /// Full URL for model list endpoint.
  String get modelsUrl => '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/models';

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'apiKey': apiKey,
    'apiFormat': apiFormat.index,
    'models': models,
    'activeModel': activeModel,
    'isActive': isActive,
  };

  factory LlmProvider.fromJson(Map<String, dynamic> json) => LlmProvider(
    id: json['id'] as String,
    name: json['name'] as String,
    baseUrl: json['baseUrl'] as String,
    apiKey: json['apiKey'] as String? ?? '',
    apiFormat: ApiFormat.values[json['apiFormat'] as int? ?? 0],
    models: (json['models'] as List<dynamic>?)?.cast<String>() ?? [],
    activeModel: json['activeModel'] as String? ?? '',
    isActive: json['isActive'] as bool? ?? false,
  );

  /// Serialize list of providers to JSON string.
  static String encodeList(List<LlmProvider> providers) =>
      jsonEncode(providers.map((p) => p.toJson()).toList());

  /// Deserialize providers from JSON string.
  static List<LlmProvider> decodeList(String json) =>
      (jsonDecode(json) as List<dynamic>)
          .map((e) => LlmProvider.fromJson(e as Map<String, dynamic>))
          .toList();
}
