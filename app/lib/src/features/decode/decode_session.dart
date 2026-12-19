// Decode's own "media sessions": a session is one pasted text, split into
// chunks. Every chunk keeps its own chat context plus its own cached translate
// and explain bubbles. Switching sessions or chunks restores that state, just
// like switching chats in the main app.
library;

import 'dart:convert';
import 'dart:io';

import 'decode_chunk.dart';

class DecodeTurn {
  const DecodeTurn({required this.role, required this.text});

  /// `user` or `assistant`, matching the role names the LLM API expects.
  final String role;
  final String text;

  Map<String, dynamic> toJson() => {'role': role, 'text': text};

  factory DecodeTurn.fromJson(Map<String, dynamic> json) => DecodeTurn(
    role: json['role'] as String? ?? 'user',
    text: json['text'] as String? ?? '',
  );
}

class DecodeSession {
  DecodeSession({
    required this.id,
    required this.title,
    required this.text,
    required this.createdAt,
    this.updatedAt = 0,
    Map<String, List<DecodeTurn>>? conversations,
    Map<String, String>? translations,
    Map<String, String>? explanations,
  }) : conversations = conversations ?? {},
       translations = translations ?? {},
       explanations = explanations ?? {};

  final String id;
  final String title;
  final String text;
  final int createdAt;
  final int updatedAt;
  final Map<String, List<DecodeTurn>> conversations;
  final Map<String, String> translations;
  final Map<String, String> explanations;

  /// Chunks are derived, never stored: editing the chunker then fixes old
  /// sessions too instead of freezing a stale split into the save file.
  List<DecodeChunk> get chunks => splitIntoDecodeChunks(text);

  static String titleFor(String text) {
    final first = text.trim().split(RegExp(r'\s+')).take(5).join(' ');
    if (first.isEmpty) return 'Untitled';
    return first.length <= 44 ? first : '${first.substring(0, 41)}…';
  }

  DecodeSession copyWithUpdated() => DecodeSession(
    id: id,
    title: title,
    text: text,
    createdAt: createdAt,
    updatedAt: DateTime.now().millisecondsSinceEpoch,
    conversations: conversations,
    translations: translations,
    explanations: explanations,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'text': text,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'conversations': conversations.map(
      (k, v) => MapEntry(k, v.map((t) => t.toJson()).toList()),
    ),
    'translations': translations,
    'explanations': explanations,
  };

  factory DecodeSession.fromJson(Map<String, dynamic> json) {
    final conversations = <String, List<DecodeTurn>>{};
    final rawConversations = json['conversations'];
    if (rawConversations is Map) {
      rawConversations.forEach((key, value) {
        if (value is! List) return;
        conversations[key.toString()] = value
            .whereType<Map>()
            .map((m) => DecodeTurn.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      });
    }
    final translations = <String, String>{};
    final rawTranslations = json['translations'];
    if (rawTranslations is Map) {
      rawTranslations.forEach((k, v) {
        if (v is String && v.isNotEmpty) translations[k.toString()] = v;
      });
    }
    final explanations = <String, String>{};
    final rawExplanations = json['explanations'];
    if (rawExplanations is Map) {
      rawExplanations.forEach((k, v) {
        if (v is String && v.isNotEmpty) explanations[k.toString()] = v;
      });
    }
    return DecodeSession(
      id: json['id'] as String? ?? 's0',
      title: json['title'] as String? ?? 'Untitled',
      text: json['text'] as String? ?? '',
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      conversations: conversations,
      translations: translations,
      explanations: explanations,
    );
  }
}

/// Small JSON store, deliberately separate from the main app's chat sessions:
/// a Decode session is not a chat and must never appear in the Chats drawer.
class DecodeStore {
  DecodeStore(this.root);

  final String root;

  File get file => File('$root/decode_sessions.json');

  /// Synchronous on purpose: these files are tiny and reading them before the
  /// first frame keeps the UI from flashing a spinner on every open (and keeps
  /// widget tests free of real async I/O under the fake clock).
  Future<List<DecodeSession>> load() async {
    try {
      if (!file.existsSync()) return <DecodeSession>[];
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List) return <DecodeSession>[];
      return decoded
          .whereType<Map>()
          .map((m) => DecodeSession.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (e) {
      return <DecodeSession>[];
    }
  }

  Future<void> save(List<DecodeSession> sessions) async {
    final scratch = File('${file.path}.tmp');
    scratch.writeAsStringSync(
      jsonEncode(sessions.map((s) => s.toJson()).toList()),
      flush: true,
    );
    if (file.existsSync()) file.deleteSync();
    scratch.renameSync(file.path);
  }

  DecodeSession create(String text) => DecodeSession(
    id: 'd${DateTime.now().microsecondsSinceEpoch}',
    title: DecodeSession.titleFor(text),
    text: text.trim(),
    createdAt: DateTime.now().millisecondsSinceEpoch,
  );
}
