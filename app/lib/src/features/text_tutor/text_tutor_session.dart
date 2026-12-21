// TextTutor's own "media sessions": a session is one pasted text, split into
// chunks. Every chunk keeps its own chat context plus its own cached translate
// and explain bubbles. Switching sessions or chunks restores that state, just
// like switching chats in the main app.
library;

import 'dart:convert';
import 'dart:io';

import 'text_tutor_chunk.dart';
import 'text_tutor_local_video.dart';
import 'text_tutor_youtube.dart';

class TextTutorTurn {
  const TextTutorTurn({required this.role, required this.text});

  /// `user` or `assistant`, matching the role names the LLM API expects.
  final String role;
  final String text;

  Map<String, dynamic> toJson() => {'role': role, 'text': text};

  factory TextTutorTurn.fromJson(Map<String, dynamic> json) => TextTutorTurn(
    role: json['role'] as String? ?? 'user',
    text: json['text'] as String? ?? '',
  );
}

class TextTutorSession {
  TextTutorSession({
    required this.id,
    required this.title,
    required this.text,
    required this.createdAt,
    this.updatedAt = 0,
    this.chunkSize = TextTutorChunkSize.small,
    this.video,
    this.localVideo,
    this.lastChunk = 0,
    Map<String, List<TextTutorTurn>>? conversations,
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
  final TextTutorChunkSize chunkSize;

  /// Present for YouTube sessions: timed subtitle cues that drive both the
  /// embedded player and the chunks.
  final TextTutorYoutubeVideo? video;

  /// Present for local-video sessions: an imported video file plus the cues
  /// from its chosen embedded or external subtitle track.
  final TextTutorLocalVideo? localVideo;

  /// True for either kind of media session (YouTube or local video).
  bool get hasMedia => video != null || localVideo != null;

  /// The chunk the learner was last on. Restored when the session is reopened
  /// (including after an app restart) so reading can continue where it stopped.
  final int lastChunk;

  final Map<String, List<TextTutorTurn>> conversations;
  final Map<String, String> translations;
  final Map<String, String> explanations;

  /// Chunks are derived from the session's own chunk-size preset, never
  /// stored: changing or fixing the chunker updates how a session splits.
  /// Video sessions derive timed chunks from their subtitle cues instead.
  List<TextTutorChunk> get chunks {
    final v = video;
    if (v != null) {
      return TextTutorYoutube.chunksFromVideo(v, size: chunkSize);
    }
    final local = localVideo;
    if (local != null) {
      return chunksFromCues(local.cues, size: chunkSize);
    }
    return splitIntoTextTutorChunks(text, size: chunkSize);
  }

  static String titleFor(String text) {
    final first = text.trim().split(RegExp(r'\s+')).take(5).join(' ');
    if (first.isEmpty) return 'Untitled';
    return first.length <= 44 ? first : '${first.substring(0, 41)}…';
  }

  TextTutorSession copyWithUpdated() => TextTutorSession(
    id: id,
    title: title,
    text: text,
    createdAt: createdAt,
    updatedAt: DateTime.now().millisecondsSinceEpoch,
    chunkSize: chunkSize,
    video: video,
    localVideo: localVideo,
    lastChunk: lastChunk,
    conversations: conversations,
    translations: translations,
    explanations: explanations,
  );

  TextTutorSession copyWithLastChunk(int chunk) => TextTutorSession(
    id: id,
    title: title,
    text: text,
    createdAt: createdAt,
    updatedAt: updatedAt,
    chunkSize: chunkSize,
    video: video,
    localVideo: localVideo,
    lastChunk: chunk < 0 ? 0 : chunk,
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
    'chunkSize': chunkSize.id,
    if (video != null) 'video': video!.toJson(),
    if (localVideo != null) 'localVideo': localVideo!.toJson(),
    'lastChunk': lastChunk,
    'conversations': conversations.map(
      (k, v) => MapEntry(k, v.map((t) => t.toJson()).toList()),
    ),
    'translations': translations,
    'explanations': explanations,
  };

  factory TextTutorSession.fromJson(Map<String, dynamic> json) {
    final conversations = <String, List<TextTutorTurn>>{};
    final rawConversations = json['conversations'];
    if (rawConversations is Map) {
      rawConversations.forEach((key, value) {
        if (value is! List) return;
        conversations[key.toString()] = value
            .whereType<Map>()
            .map((m) => TextTutorTurn.fromJson(Map<String, dynamic>.from(m)))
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
    final rawVideo = json['video'];
    return TextTutorSession(
      id: json['id'] as String? ?? 's0',
      title: json['title'] as String? ?? 'Untitled',
      text: json['text'] as String? ?? '',
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      chunkSize: TextTutorChunkSize.fromId(json['chunkSize'] as String?),
      video: rawVideo is Map
          ? TextTutorYoutubeVideo.fromJson(Map<String, dynamic>.from(rawVideo))
          : null,
      localVideo: json['localVideo'] is Map
          ? TextTutorLocalVideo.fromJson(
              Map<String, dynamic>.from(json['localVideo'] as Map),
            )
          : null,
      lastChunk: (json['lastChunk'] as num?)?.toInt() ?? 0,
      conversations: conversations,
      translations: translations,
      explanations: explanations,
    );
  }
}

/// Small JSON store, deliberately separate from the main app's chat sessions:
/// a TextTutor session is not a chat and must never appear in the Chats drawer.
class TextTutorStore {
  TextTutorStore(this.root);

  final String root;

  File get file => File('$root/text_tutor_sessions.json');

  /// Synchronous on purpose: these files are tiny and reading them before the
  /// first frame keeps the UI from flashing a spinner on every open (and keeps
  /// widget tests free of real async I/O under the fake clock).
  Future<List<TextTutorSession>> load() async {
    try {
      if (!file.existsSync()) return <TextTutorSession>[];
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List) return <TextTutorSession>[];
      return decoded
          .whereType<Map>()
          .map((m) => TextTutorSession.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (e) {
      return <TextTutorSession>[];
    }
  }

  Future<void> save(List<TextTutorSession> sessions) async {
    final scratch = File('${file.path}.tmp');
    scratch.writeAsStringSync(
      jsonEncode(sessions.map((s) => s.toJson()).toList()),
      flush: true,
    );
    if (file.existsSync()) file.deleteSync();
    scratch.renameSync(file.path);
  }

  TextTutorSession create(
    String text, {
    TextTutorChunkSize chunkSize = TextTutorChunkSize.small,
    TextTutorYoutubeVideo? video,
    TextTutorLocalVideo? localVideo,
    String? title,
  }) => TextTutorSession(
    id: 'd${DateTime.now().microsecondsSinceEpoch}',
    title:
        title ??
        video?.title ??
        localVideo?.title ??
        TextTutorSession.titleFor(text),
    text: text.trim(),
    createdAt: DateTime.now().millisecondsSinceEpoch,
    chunkSize: chunkSize,
    video: video,
    localVideo: localVideo,
  );

  TextTutorSession createVideo(
    TextTutorYoutubeVideo video, {
    TextTutorChunkSize chunkSize = TextTutorChunkSize.small,
  }) => create(
    video.transcriptText,
    chunkSize: chunkSize,
    video: video,
    title: video.title.isNotEmpty ? video.title : 'YouTube ${video.videoId}',
  );

  TextTutorSession createLocalVideo(
    TextTutorLocalVideo video, {
    TextTutorChunkSize chunkSize = TextTutorChunkSize.small,
  }) => create(
    video.transcriptText,
    chunkSize: chunkSize,
    localVideo: video,
    title: video.title.isNotEmpty ? video.title : 'Local video',
  );
}
