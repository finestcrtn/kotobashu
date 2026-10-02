import 'package:flutter/foundation.dart';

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
    this.sentences,
    this.mode,
    this.correction,
    this.turnIndex,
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

  /// Index of this message's turn in the persisted transcript, when it has one.
  ///
  /// Null on the wire and settable after construction, because the index only
  /// exists once the store has taken the turn -- but it is ALSO a constructor
  /// argument, which is not redundancy.
  ///
  /// It was a mutable field only, and two places rebuilt a message without
  /// passing it: the correction pass that replaces the user's bubble when the
  /// reply lands, and the loader that rebuilds bubbles from the transcript on
  /// launch. Both silently produced messages with no undo available, which is
  /// exactly the bug it was added to prevent. Making it part of the value means
  /// a rebuild has to think about it, and the two call sites now do.
  ///
  /// Why it exists at all: the UI list and the transcript are NOT in lockstep. A
  /// roleplay initiation writes a turn that is never shown as a bubble
  /// (`_sendText(hidden: true)`), so positional indexing between the two drifts
  /// and an undo would cut the transcript in the wrong place -- resurrecting the
  /// very turn it was meant to remove. The reference is explicit, not counted.
  int? turnIndex;

  /// mode in effect for this message ("free"|"roleplay"|"learn").
  final String? mode;

  /// Rich UI metadata parsed from the turn's `<json>` block (corrections,
  /// suggested replies, turn type…). Null → plain-text rendering only.
  final StructuredReply? structured;

  /// App-computed LLM-D correction verdict for a user message. Null → not
  /// checked (plain bubble, no tick).
  final UserCorrection? correction;

  /// End-of-scene review attached to the assistant turn that closed a scene.

  /// Pre-split subtitle sentences for the reply; caller may pass a cached
  /// list, otherwise derived lazily from [text]. Immutable per message.
  final List<String>? sentences;

  bool get isUser => role == MessageRole.user;
  bool get isAssistant => role == MessageRole.assistant;
  bool get hasSuggested => structured?.suggestedReplies.isNotEmpty ?? false;
  bool get isInfoTurn => false;
  bool get hasCorrection => structured?.hasCorrection ?? false;
}


/// Whether undo may be offered for the message at [index].
///
/// This is "I did not mean to send that", not history editing: only the most
/// recent USER message qualifies. Undoing anything earlier is reachable by undoing
/// forwards from there, which keeps the rule trivial to reason about -- there is
/// at most one button on screen and it always does the same thing.
///
/// Returns false for an index out of range, for the app's own messages, and for
/// a user message with no stored turn, because there would be nothing to take
/// back and a button that does nothing is worse than no button.
bool canUndoMessage(List<ChatMessage> messages, int index) {
  if (index < 0 || index >= messages.length) return false;
  if (!messages[index].isUser) return false;
  if (messages[index].turnIndex == null) return false;
  for (var i = messages.length - 1; i > index; i--) {
    if (messages[i].isUser) return false;
  }
  return true;
}
