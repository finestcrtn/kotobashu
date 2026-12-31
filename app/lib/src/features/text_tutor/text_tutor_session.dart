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
    this.subtitleOffsetMs = 0,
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

  /// Per-session subtitle timing shift, in milliseconds. Positive values delay
  /// captions (subs came too early), negative values bring them forward (subs
  /// came too late). Stored on the session so it survives reopening it.
  final int subtitleOffsetMs;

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
  /// Video sessions derive timed chunks from their subtitle cues and apply
  /// this session's [subtitleOffsetMs] to those timings.
  List<TextTutorChunk> get chunks {
    List<TextTutorChunk> derived;
    final v = video;
    final local = localVideo;
    if (v != null) {
      derived = TextTutorYoutube.chunksFromVideo(v, size: chunkSize);
    } else if (local != null) {
      derived = chunksFromCues(local.cues, size: chunkSize);
    } else {
      return splitIntoTextTutorChunks(text, size: chunkSize);
    }
    return _shiftChunkTimings(derived, subtitleOffsetMs);
  }

  static List<TextTutorChunk> _shiftChunkTimings(
    List<TextTutorChunk> chunks,
    int offsetMs,
  ) {
    if (offsetMs == 0) return chunks;
    return [
      for (final c in chunks)
        TextTutorChunk(
          index: c.index,
          text: c.text,
          startMs: c.startMs == null
              ? null
              : _clampStartTime(c.startMs! + offsetMs),
          endMs: c.endMs == null
              ? null
              : _clampEndTime(
                  c.endMs! + offsetMs,
                  _clampStartTime(c.startMs! + offsetMs),
                ),
        ),
    ];
  }

  static int _clampStartTime(int ms) => ms < 0 ? 0 : ms;

  static int _clampEndTime(int ms, int start) =>
      ms <= start ? start + 200 : ms;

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
    subtitleOffsetMs: subtitleOffsetMs,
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
    subtitleOffsetMs: subtitleOffsetMs,
    video: video,
    localVideo: localVideo,
    lastChunk: chunk < 0 ? 0 : chunk,
    conversations: conversations,
    translations: translations,
    explanations: explanations,
  );

  TextTutorSession copyWithSubtitleOffset(int offsetMs) => TextTutorSession(
    id: id,
    title: title,
    text: text,
    createdAt: createdAt,
    updatedAt: updatedAt,
    chunkSize: chunkSize,
    subtitleOffsetMs: offsetMs,
    video: video,
    localVideo: localVideo,
    lastChunk: lastChunk,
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
    'subtitleOffsetMs': subtitleOffsetMs,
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
      subtitleOffsetMs: (json['subtitleOffsetMs'] as num?)?.toInt() ?? 0,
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
    int subtitleOffsetMs = 0,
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
    subtitleOffsetMs: subtitleOffsetMs,
    video: video,
    localVideo: localVideo,
  );

  TextTutorSession createVideo(
    TextTutorYoutubeVideo video, {
    TextTutorChunkSize chunkSize = TextTutorChunkSize.small,
    int subtitleOffsetMs = 0,
  }) => create(
    video.transcriptText,
    chunkSize: chunkSize,
    subtitleOffsetMs: subtitleOffsetMs,
    video: video,
    title: video.title.isNotEmpty ? video.title : 'YouTube ${video.videoId}',
  );

  TextTutorSession createLocalVideo(
    TextTutorLocalVideo video, {
    TextTutorChunkSize chunkSize = TextTutorChunkSize.small,
    int subtitleOffsetMs = 0,
  }) => create(
    video.transcriptText,
    chunkSize: chunkSize,
    subtitleOffsetMs: subtitleOffsetMs,
    localVideo: video,
    title: video.title.isNotEmpty ? video.title : 'Local video',
  );
}
