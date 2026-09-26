import 'package:flutter/foundation.dart';

import '../../core/brain/compaction/scene_reviewer.dart';
import '../../core/brain/correct_reply.dart';
import '../../core/brain/output/json_reply.dart';
import '../../core/brain/output/reply_parser.dart';

enum MessageRole { user, assistant, system }

class ChatMessage {
  ChatMessage({
    required this.role,
    required this.text,
    this.meta,
    this.audioPath,
    this.audioDuration,
    DateTime? timestamp,
    this.structured,
    this.sceneReport,
    this.sentences,
    this.mode,
    this.correction,
    String? id,
  }) : timestamp = timestamp ?? DateTime.now(),
       id = id ?? DateTime.now().microsecondsSinceEpoch.toString();

  final MessageRole role;
  final String text;
  final ReplyMeta? meta;
  final String? audioPath;
  final Duration? audioDuration;
  final DateTime timestamp;
  final String id;
  final ValueNotifier<bool> isPlaying = ValueNotifier(false);

  /// mode in effect for this message ("free"|"roleplay"|"learn").
  final String? mode;

  /// Rich UI metadata parsed from the turn's `<json>` block (corrections,
  /// suggested replies, turn type…). Null → plain-text rendering only.
  final StructuredReply? structured;

  /// App-computed LLM-D correction verdict for a user message. Null → not
  /// checked (plain bubble, no tick).
  final UserCorrection? correction;

  /// End-of-scene review attached to the assistant turn that closed a scene.
  final SceneReport? sceneReport;

  /// Pre-split subtitle sentences for the reply; caller may pass a cached
  /// list, otherwise derived lazily from [text]. Immutable per message.
  final List<String>? sentences;

  bool get isUser => role == MessageRole.user;
  bool get isAssistant => role == MessageRole.assistant;
  bool get hasSuggested => structured?.suggestedReplies.isNotEmpty ?? false;
  bool get isInfoTurn => false;
  bool get hasCorrection => structured?.hasCorrection ?? false;
}
