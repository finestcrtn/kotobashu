import 'dart:convert';

import '../memory/memory_update.dart';

/// Structured teaching content that comes back alongside the spoken reply.
class ReplyMeta {
  const ReplyMeta({
    this.corrections = const [],
    this.translations = const [],
    this.notes = const [],
    this.suggestions = const [],
  });

  final List<String> corrections;
  final List<String> translations;
  final List<String> notes;
  final List<String> suggestions;

  bool get hasContent =>
      corrections.isNotEmpty ||
      translations.isNotEmpty ||
      notes.isNotEmpty ||
      suggestions.isNotEmpty;

  Map<String, dynamic> toJson() => {
        if (corrections.isNotEmpty) 'corrections': corrections,
        if (translations.isNotEmpty) 'translations': translations,
        if (notes.isNotEmpty) 'notes': notes,
        if (suggestions.isNotEmpty) 'suggestions': suggestions,
      };

  factory ReplyMeta.fromJson(Map<String, dynamic> json) {
    List<String> list(String key) {
      final v = json[key];
      if (v is List) {
        return v.whereType<String>().toList();
      }
      if (v is String && v.trim().isNotEmpty) {
        return [v];
      }
      return const [];
    }

    return ReplyMeta(
      corrections: list('corrections'),
      translations: list('translations'),
      notes: list('notes'),
      suggestions: list('suggestions'),
    );
  }
}

/// One assistant turn: the part that should be spoken aloud + structured
/// teaching content + the memory update to apply + the raw model output (kept
/// for history/compression).
class AssistantTurn {
  const AssistantTurn({
    required this.speakText,
    required this.meta,
    this.memory = MemoryUpdate.empty,
    required this.raw,
  });

  final String speakText;
  final ReplyMeta meta;
  final MemoryUpdate memory;
  final String raw;

  /// True when the model reply actually used the hybrid format (contained a
  /// `[[SPEAK]]`, `[[META]]`, or `[[MEMORY]]` block). Plain / unmarked output
  /// (e.g. an error or refusal echoed as free text) is NOT considered a valid
  /// marked reply and must never reach the user or the TTS.
  bool get isMarked =>
      raw.contains(_ReplyMarkers.speakOpen) ||
      raw.contains(_ReplyMarkers.metaOpen) ||
      raw.contains(_ReplyMarkers.memoryOpen);
}

abstract final class _ReplyMarkers {
  static const speakOpen = '[[SPEAK]]';
  static const speakClose = '[[/SPEAK]]';
  static const metaOpen = '[[META]]';
  static const metaClose = '[[/META]]';
  static const memoryOpen = '[[MEMORY]]';
  static const memoryClose = '[[/MEMORY]]';
}

/// Tolerant, incremental parser for the hybrid reply format:
///
///   [[SPEAK]]
///   `only text to read aloud`
///   [[/SPEAK]]
///   [[META]]
///   {"corrections": [...], "translations": [...], "notes": [...], "suggestions": [...]}
///   [[/META]]
///
/// Works on a partially-streamed buffer: the SPEAK block is usable as soon as
/// it opens; an incomplete META block is silently ignored until it closes.
/// If a model forgets the format entirely, the whole output is treated as the
/// spoken text (graceful degradation).
class ReplyParser {
  static const _speakOpen = _ReplyMarkers.speakOpen;
  static const _speakClose = _ReplyMarkers.speakClose;
  static const _metaOpen = _ReplyMarkers.metaOpen;
  static const _metaClose = _ReplyMarkers.metaClose;
  static const _memoryOpen = _ReplyMarkers.memoryOpen;
  static const _memoryClose = _ReplyMarkers.memoryClose;

  static AssistantTurn parse(String raw) {
    final speak = _extractSpeak(raw);
    final meta = _extractMeta(raw);
    final memory = _extractMemory(raw);
    return AssistantTurn(
      speakText: speak,
      meta: meta,
      memory: memory,
      raw: raw,
    );
  }

  static String _extractSpeak(String raw) {
    final start = raw.indexOf(_speakOpen);
    if (start != -1) {
      final contentStart = start + _speakOpen.length;
      final close = raw.indexOf(_speakClose, contentStart);
      if (close != -1) {
        return raw.substring(contentStart, close).trim();
      }
      return raw.substring(contentStart).trim();
    }
    final metaStart = raw.indexOf(_metaOpen);
    if (metaStart != -1) {
      return raw.substring(0, metaStart).trim();
    }
    final memoryStart = raw.indexOf(_memoryOpen);
    if (memoryStart != -1) {
      return raw.substring(0, memoryStart).trim();
    }
    return raw.trim();
  }

  static MemoryUpdate _extractMemory(String raw) {
    final start = raw.indexOf(_memoryOpen);
    if (start == -1) return MemoryUpdate.empty;
    final contentStart = start + _memoryOpen.length;
    final close = raw.indexOf(_memoryClose, contentStart);
    if (close == -1) {
      final jsonText = _trailingJson(raw.substring(contentStart));
      if (jsonText.isEmpty) return MemoryUpdate.empty;
      return _decodeMemory(jsonText);
    }
    return _decodeMemory(raw.substring(contentStart, close).trim());
  }

  static MemoryUpdate _decodeMemory(String jsonText) {
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map<String, dynamic>) {
        return MemoryUpdate.fromJson(decoded);
      }
    } catch (_) {}
    return MemoryUpdate.empty;
  }

  static ReplyMeta _extractMeta(String raw) {
    final start = raw.indexOf(_metaOpen);
    if (start == -1) return const ReplyMeta();
    final contentStart = start + _metaOpen.length;

    final close = raw.indexOf(_metaClose, contentStart);
    final String jsonText;
    if (close != -1) {
      jsonText = raw.substring(contentStart, close).trim();
    } else {
      jsonText = _trailingJson(raw.substring(contentStart));
      if (jsonText.isEmpty) return const ReplyMeta();
    }

    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map<String, dynamic>) {
        return ReplyMeta.fromJson(decoded);
      }
    } catch (_) {}
    return const ReplyMeta();
  }

  /// Finds the largest balanced JSON object at the tail of a partial meta
  /// block (streamed JSON may not be closed with `[[/META]]` yet).
  static String _trailingJson(String text) {
    var depth = 0;
    var lastClose = -1;
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (c == 123) depth++; // {
      if (c == 125) {
        depth--;
        if (depth == 0) lastClose = i;
      }
      if (depth < 0) return '';
    }
    if (lastClose < 0) {
      // Whole-thing JSON being built up: try to grab from the opening brace.
      final open = text.indexOf('{');
      if (open < 0) return '';
      final candidate = text.substring(open);
      try {
        jsonDecode(candidate);
        return candidate;
      } catch (_) {
        return '';
      }
    }
    return text.substring(0, lastClose + 1);
  }
}