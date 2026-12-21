// Local-video import for TextTutor. A video file becomes an ordinary timed
// session: its subtitle track (embedded or an external subtitle file) supplies
// the cues, and those cues become chunks exactly like YouTube subtitles do.
//
// Nothing here invents a media stack. libmpv through media_kit lists and
// switches the embedded audio/subtitle tracks and renders the video; FFmpeg
// through ffmpeg_kit converts any common subtitle format into SRT. TextTutor
// only reads the resulting timed text and feeds it to the existing session.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

import '../../core/debug/debug_log.dart';
import 'text_tutor_chunk.dart';

enum TextTutorMediaTrackKind { audio, subtitle }

/// One track found inside a local video file. [index] is its 0-based position
/// among tracks of the same kind: it is both the `0:s:N` / `0:a:N` stream used
/// by FFmpeg and the offset into media_kit's track list (which starts with the
/// synthetic `auto` and `no` entries).
class TextTutorMediaTrack {
  const TextTutorMediaTrack({
    required this.index,
    required this.kind,
    this.title,
    this.language,
    this.codec,
    this.isDefault = false,
  });

  final int index;
  final TextTutorMediaTrackKind kind;
  final String? title;
  final String? language;
  final String? codec;
  final bool isDefault;

  String get label {
    final parts = <String>[
      if (title != null && title!.trim().isNotEmpty) title!.trim(),
      if (language != null && language!.trim().isNotEmpty) language!.trim(),
      if (codec != null && codec!.trim().isNotEmpty) codec!.trim(),
    ];
    return parts.isEmpty ? 'Track ${index + 1}' : parts.join(' · ');
  }

  Map<String, dynamic> toJson() => {
    'index': index,
    'kind': kind.name,
    if (title != null) 'title': title,
    if (language != null) 'language': language,
    if (codec != null) 'codec': codec,
    'isDefault': isDefault,
  };

  factory TextTutorMediaTrack.fromJson(Map<String, dynamic> json) =>
      TextTutorMediaTrack(
        index: (json['index'] as num?)?.toInt() ?? 0,
        kind: json['kind'] == 'audio'
            ? TextTutorMediaTrackKind.audio
            : TextTutorMediaTrackKind.subtitle,
        title: json['title'] as String?,
        language: json['language'] as String?,
        codec: json['codec'] as String?,
        isDefault: json['isDefault'] == true,
      );
}

class TextTutorMediaTracks {
  const TextTutorMediaTracks({
    required this.audio,
    required this.subtitle,
    required this.durationMs,
  });

  final List<TextTutorMediaTrack> audio;
  final List<TextTutorMediaTrack> subtitle;
  final int durationMs;
}

/// A local video plus the subtitle cues that drive its study chunks. The video
/// file itself is referenced by path (never copied) — sessions stay small and
/// the app remains local-first.
class TextTutorLocalVideo {
  const TextTutorLocalVideo({
    required this.filePath,
    required this.title,
    required this.cues,
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.selectedAudioIndex = 0,
    this.selectedSubtitleIndex = 0,
    this.subtitleFilePath,
    this.subtitleFileLabel,
  });

  final String filePath;
  final String title;
  final List<TextTutorCue> cues;
  final List<TextTutorMediaTrack> audioTracks;
  final List<TextTutorMediaTrack> subtitleTracks;
  final int selectedAudioIndex;
  final int selectedSubtitleIndex;

  /// When set, an external subtitle file (not an embedded track) is the chunk
  /// source and is also displayed by the player.
  final String? subtitleFilePath;
  final String? subtitleFileLabel;

  bool get usesExternalSubtitle => subtitleFilePath != null;

  String get subtitleLabel {
    if (usesExternalSubtitle) {
      return subtitleFileLabel ?? 'Subtitle file';
    }
    if (selectedSubtitleIndex >= 0 &&
        selectedSubtitleIndex < subtitleTracks.length) {
      return subtitleTracks[selectedSubtitleIndex].label;
    }
    return 'No subtitles';
  }

  String get transcriptText => cues.map((c) => c.text).join('\n');

  Map<String, dynamic> toJson() => {
    'filePath': filePath,
    'title': title,
    'cues': cues.map((c) => c.toJson()).toList(),
    'audioTracks': audioTracks.map((t) => t.toJson()).toList(),
    'subtitleTracks': subtitleTracks.map((t) => t.toJson()).toList(),
    'selectedAudioIndex': selectedAudioIndex,
    'selectedSubtitleIndex': selectedSubtitleIndex,
    if (subtitleFilePath != null) 'subtitleFilePath': subtitleFilePath,
    if (subtitleFileLabel != null) 'subtitleFileLabel': subtitleFileLabel,
  };

  factory TextTutorLocalVideo.fromJson(Map<String, dynamic> json) {
    List<TextTutorMediaTrack> tracks(String key, TextTutorMediaTrackKind kind) {
      final raw = json[key];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(
            (m) => TextTutorMediaTrack.fromJson(Map<String, dynamic>.from(m)),
          )
          .where((t) => t.kind == kind)
          .toList();
    }

    final rawCues = json['cues'];
    final cues = <TextTutorCue>[];
    if (rawCues is List) {
      for (final item in rawCues) {
        if (item is Map) {
          final cue = TextTutorCue.fromJson(Map<String, dynamic>.from(item));
          final cleaned = TextTutorLocalVideoService.cleanCueText(cue.text);
          if (cleaned.isNotEmpty) {
            cues.add(
              TextTutorCue(
                text: cleaned,
                startMs: cue.startMs,
                endMs: cue.endMs,
              ),
            );
          }
        }
      }
    }
    return TextTutorLocalVideo(
      filePath: json['filePath'] as String? ?? '',
      title: json['title'] as String? ?? '',
      cues: cues,
      audioTracks: tracks('audioTracks', TextTutorMediaTrackKind.audio),
      subtitleTracks: tracks(
        'subtitleTracks',
        TextTutorMediaTrackKind.subtitle,
      ),
      selectedAudioIndex: (json['selectedAudioIndex'] as num?)?.toInt() ?? 0,
      selectedSubtitleIndex:
          (json['selectedSubtitleIndex'] as num?)?.toInt() ?? 0,
      subtitleFilePath: json['subtitleFilePath'] as String?,
      subtitleFileLabel: json['subtitleFileLabel'] as String?,
    );
  }
}

enum TextTutorLocalVideoFailure {
  cancelled,
  unsupportedFile,
  missingFile,
  probeFailed,
  extractionFailed,
  noCues,
}

class TextTutorLocalVideoException implements Exception {
  const TextTutorLocalVideoException(this.kind, [this.detail = '']);

  final TextTutorLocalVideoFailure kind;
  final String detail;

  String get message => switch (kind) {
    TextTutorLocalVideoFailure.cancelled => 'Import cancelled.',
    TextTutorLocalVideoFailure.unsupportedFile =>
      'Choose a video file (mkv, mp4, mov, webm, avi) or a subtitle file '
          '(srt, vtt, ass, ssa, ttml, sub).',
    TextTutorLocalVideoFailure.missingFile =>
      'The video or subtitle file is no longer available. Move it back and '
          'import it again.',
    TextTutorLocalVideoFailure.probeFailed =>
      'Could not read the tracks in this video. The file may be damaged or '
          'use an unsupported container.',
    TextTutorLocalVideoFailure.extractionFailed =>
      'Could not read subtitles from this file. Try choosing a subtitle file '
          'manually.',
    TextTutorLocalVideoFailure.noCues =>
      'No timed subtitles were found. Choose a subtitle file to study with.',
  };

  @override
  String toString() =>
      'TextTutorLocalVideoException($kind): $message'
      '${detail.isEmpty ? '' : ' — $detail'}';
}

class TextTutorPickedFile {
  const TextTutorPickedFile({required this.path, required this.name});

  final String path;
  final String name;
}

/// Test seams. The page injects canned pickers/probers in widget tests so no
/// OS dialog, native player or FFmpeg binary is needed there.
typedef TextTutorVideoPicker = Future<TextTutorPickedFile?> Function();
typedef TextTutorSubtitlePicker = Future<TextTutorPickedFile?> Function();
typedef TextTutorVideoProber = Future<TextTutorMediaTracks> Function(
  String path,
);
typedef TextTutorCueLoader = Future<List<TextTutorCue>> Function(
  String videoPath,
  int? subtitleIndex,
  String externalSubtitlePath,
  String workDir,
);

class TextTutorLocalVideoService {
  TextTutorLocalVideoService._();

  static const videoExtensions = [
    'mkv',
    'mp4',
    'm4v',
    'mov',
    'webm',
    'avi',
    'ogv',
    'ts',
    'flv',
    'wmv',
  ];

  static const subtitleExtensions = [
    'srt',
    'vtt',
    'ass',
    'ssa',
    'ttml',
    'dfxp',
    'sub',
    'smi',
    'xml',
  ];

  static Future<TextTutorPickedFile?> pickVideo() async {
    // Android's SAF picker filters by MIME type; MIDI-style extension filters
    // make many video files unselectable there, same as with text imports.
    final files = Platform.isAndroid
        ? await FilePicker.pickFiles(type: FileType.video)
        : await FilePicker.pickFiles(
            type: FileType.custom,
            allowedExtensions: videoExtensions,
          );
    if (files.isEmpty) return null;
    final file = files.first;
    final path = file.path;
    if (path == null) {
      throw const TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.missingFile,
      );
    }
    return TextTutorPickedFile(path: path, name: file.name);
  }

  static Future<TextTutorPickedFile?> pickSubtitle() async {
    final files = Platform.isAndroid
        ? await FilePicker.pickFiles(type: FileType.any)
        : await FilePicker.pickFiles(
            type: FileType.custom,
            allowedExtensions: subtitleExtensions,
          );
    if (files.isEmpty) return null;
    final file = files.first;
    final path = file.path;
    if (path == null) {
      throw const TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.missingFile,
      );
    }
    return TextTutorPickedFile(path: path, name: file.name);
  }

  /// Open the file once with libmpv (paused) and read its real track list.
  /// media_kit's lists start with synthetic `auto` and `no` entries, which we
  /// skip so index 0 is the first real track — matching FFmpeg's 0:s:0.
  static Future<TextTutorMediaTracks> probe(String path) async {
    if (!File(path).existsSync()) {
      throw const TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.missingFile,
      );
    }
    // Once libmpv has been used by a video session, FFprobeKit's output/log
    // capture in the same process goes empty (native symbol collision), so
    // tracks must come from libmpv itself. mpv publishes `track-list`
    // asynchronously after open(), so wait for the real entries instead of
    // reading the immediate state, which only holds `auto`/`no`.
    final player = Player();
    try {
      await player
          .open(Media(Uri.file(path).toString()), play: false)
          .timeout(const Duration(seconds: 30));
      await player.stream.tracks
          .firstWhere((t) => t.audio.length > 2 || t.subtitle.length > 2)
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => player.state.tracks,
          );
      final tracks = player.state.tracks;
      final audio = <TextTutorMediaTrack>[];
      for (var i = 2; i < tracks.audio.length; i++) {
        final t = tracks.audio[i];
        audio.add(
          TextTutorMediaTrack(
            index: audio.length,
            kind: TextTutorMediaTrackKind.audio,
            title: t.title,
            language: t.language,
            codec: t.codec,
            isDefault: t.isDefault ?? false,
          ),
        );
      }
      final subtitle = <TextTutorMediaTrack>[];
      for (var i = 2; i < tracks.subtitle.length; i++) {
        final t = tracks.subtitle[i];
        subtitle.add(
          TextTutorMediaTrack(
            index: subtitle.length,
            kind: TextTutorMediaTrackKind.subtitle,
            title: t.title,
            language: t.language,
            codec: t.codec,
            isDefault: t.isDefault ?? false,
          ),
        );
      }
      DebugLog.log(
        'TT-LOCAL',
        'probe ${p.basename(path)} audio=${audio.length} '
            'subtitle=${subtitle.length}',
      );
      return TextTutorMediaTracks(
        audio: audio,
        subtitle: subtitle,
        durationMs: player.state.duration.inMilliseconds,
      );
    } on TextTutorLocalVideoException {
      rethrow;
    } catch (e) {
      DebugLog.log('TT-LOCAL', 'probe failed $e');
      throw TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.probeFailed,
        e.toString(),
      );
    } finally {
      await player.dispose();
    }
  }

  /// Load cues from the chosen source: an embedded stream when [subtitleIndex]
  /// is set, otherwise a previously picked external subtitle file. [workDir]
  /// holds the short-lived intermediate files.
  static Future<List<TextTutorCue>> loadCues(
    String videoPath,
    int? subtitleIndex,
    String externalSubtitlePath,
    String workDir,
  ) async {
    final embedded = embeddedIndexFor(subtitleIndex);
    if (embedded != null) {
      return extractEmbedded(videoPath, embedded, workDir);
    }
    if (externalSubtitlePath.isNotEmpty) {
      return readSubtitleFile(externalSubtitlePath, workDir);
    }
    throw const TextTutorLocalVideoException(TextTutorLocalVideoFailure.noCues);
  }

  /// The dialog uses -1 for "no embedded track selected" (external subtitle
  /// file). Passing that to ffmpeg would map a nonexistent 0:s:-1 stream.
  static int? embeddedIndexFor(int? index) =>
      (index != null && index >= 0) ? index : null;

  /// `ffmpeg -map 0:s:N -c:s srt` — a stream copy-style conversion of one
  /// embedded subtitle track into plain SRT. Works for SRT/ASS/SSA/PGS text
  /// tracks in mkv/mp4/mov and needs no OCR.
  static Future<List<TextTutorCue>> extractEmbedded(
    String videoPath,
    int subtitleIndex,
    String workDir,
  ) async {
    if (!File(videoPath).existsSync()) {
      throw const TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.missingFile,
      );
    }
    final out = '${workDir}/tt_subtitle_embedded.srt';
    await _runFfmpeg([
      '-i',
      videoPath,
      '-map',
      '0:s:$subtitleIndex',
      '-c:s',
      'srt',
      out,
    ]);
    return _readCues(out);
  }

  /// Any subtitle file FFmpeg understands becomes SRT first, so one small SRT
  /// reader covers srt/vtt/ass/ssa/ttml/sub/smi. The file is decoded here (with
  /// the same charset fallbacks as text imports) and rewritten as UTF-8 before
  /// FFmpeg sees it — legacy Shift_JIS and CP1251 subtitle files then work too.
  static Future<List<TextTutorCue>> readSubtitleFile(
    String path,
    String workDir,
  ) async {
    final source = File(path);
    if (!source.existsSync()) {
      throw const TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.missingFile,
      );
    }
    final ext = p.extension(path).toLowerCase();
    final decoded = decodeText(await source.readAsBytes());
    final utf8Copy = '$workDir/tt_subtitle_source$ext';
    final out = '$workDir/tt_subtitle_external.srt';
    await File(utf8Copy).writeAsString(decoded);
    await _runFfmpeg(['-i', utf8Copy, '-c:s', 'srt', out]);
    return _readCues(out);
  }

  static Future<void> _runFfmpeg(List<String> args) async {
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      ...args,
    ]);
    final code = await session.getReturnCode();
    if (ReturnCode.isSuccess(code)) return;
    final logs = await session.getLogs();
    final detail = logs.isEmpty ? '' : logs.last.getMessage();
    DebugLog.log('TT-LOCAL', 'ffmpeg failed ${args.join(' ')} — $detail');
    throw TextTutorLocalVideoException(
      TextTutorLocalVideoFailure.extractionFailed,
      detail,
    );
  }

  static Future<List<TextTutorCue>> _readCues(String path) async {
    final file = File(path);
    if (!file.existsSync()) {
      throw const TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.extractionFailed,
        'no subtitle output',
      );
    }
    final cues = parseSrt(await file.readAsString());
    if (cues.isEmpty) {
      throw const TextTutorLocalVideoException(
        TextTutorLocalVideoFailure.noCues,
      );
    }
    return cues;
  }

  /// Parse SubRip timing blocks. Also accepts WebVTT: cue identifiers, the
  /// `WEBVTT` header and position settings are ignored, and the text between a
  /// timestamp and the next blank line becomes one cue.
  static List<TextTutorCue> parseSrt(String raw) {
    final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = text.split('\n');
    final fullTimestamp = RegExp(
      r'^\s*(\d{2}:\d{2}:\d{2})[.,](\d{3})\s*-->\s*'
      r'(\d{2}:\d{2}:\d{2})[.,](\d{3})',
    );
    // WebVTT allows MM:SS.mmm when the hour is zero.
    final shortTimestamp = RegExp(
      r'^\s*(\d{2}:\d{2})[.,](\d{3})\s*-->\s*'
      r'(\d{2}:\d{2})[.,](\d{3})',
    );
    RegExpMatch? matchFor(String line) =>
        fullTimestamp.firstMatch(line) ?? shortTimestamp.firstMatch(line);
    final cues = <TextTutorCue>[];
    var i = 0;
    while (i < lines.length) {
      final match = matchFor(lines[i]);
      if (match == null) {
        i++;
        continue;
      }
      final start = _ms(match.group(1)!, match.group(2)!);
      final end = _ms(match.group(3)!, match.group(4)!);
      i++;
      final baseLines = <String>[];
      final dialogueLines = <String>[];
      while (i < lines.length &&
          lines[i].trim().isNotEmpty &&
          matchFor(lines[i]) == null) {
        final line = lines[i].trim();
        if (!_isPositionSetting(line)) {
          final base = _cleanLine(line);
          if (base.isNotEmpty) {
            baseLines.add(base);
            final withoutLabel = _stripSpeakerLabels(base);
            if (withoutLabel.isNotEmpty) dialogueLines.add(withoutLabel);
          }
        }
        i++;
      }
      // A cue that is ONLY a bracketed description (a sound effect, a smile)
      // has no dialogue left after label stripping; keep it as-is. When real
      // dialogue remains, use the label-free version so character names never
      // reach the chunks.
      final cueText = (dialogueLines.isNotEmpty ? dialogueLines : baseLines)
          .join('\n')
          .trim();
      if (cueText.isNotEmpty && !_isDrawing(cueText) && end > start) {
        cues.add(TextTutorCue(text: cueText, startMs: start, endMs: end));
      }
    }
    return cues;
  }

  static int _ms(String hms, String millis) {
    final parts = hms.split(':');
    // WebVTT omits the hour when it is zero: MM:SS.mmm.
    final h = parts.length == 3 ? int.tryParse(parts[0]) ?? 0 : 0;
    final m = int.tryParse(parts[parts.length - 2]) ?? 0;
    final s = int.tryParse(parts.last) ?? 0;
    return ((h * 3600 + m * 60 + s) * 1000) + (int.tryParse(millis) ?? 0);
  }

  static bool _isPositionSetting(String line) {
    final lower = line.toLowerCase();
    return lower.startsWith('align:') ||
        lower.startsWith('line:') ||
        lower.startsWith('position:') ||
        lower.startsWith('size:') ||
        lower.startsWith('vertical:');
  }

  /// ASS draw commands (shapes, not dialogue) are decoded into SRT as lines
  /// like `m 0 0 l 100 0 100 100 0 100`. They must never become study text.
  static bool _isDrawing(String text) {
    final first = text.trimLeft();
    if (first.isEmpty || first[0].toLowerCase() != 'm') return false;
    return RegExp(r'^[mlbspcMLBSPC0-9\s,.\-]+$').hasMatch(text.trim());
  }

  /// Cleans one already-extracted subtitle cue. Used when loading sessions
  /// saved by older versions so their stored cues also lose speaker labels and
  /// readings without re-importing the video.
  static String cleanCueText(String text) {
    final baseLines = <String>[];
    final dialogueLines = <String>[];
    for (final raw in text.split('\n')) {
      final base = _cleanLine(raw);
      if (base.isEmpty) continue;
      baseLines.add(base);
      final without = _stripSpeakerLabels(base);
      if (without.isNotEmpty) dialogueLines.add(without);
    }
    return (dialogueLines.isNotEmpty ? dialogueLines : baseLines)
        .join('\n')
        .trim();
  }

  static String _cleanLine(String line) {
    var out = line.replaceAll(RegExp(r'\{[^}]*\}'), '');
    out = out.replaceAll(RegExp(r'<[^>]+>'), '');
    out = out.replaceAll('&nbsp;', ' ');
    out = out.replaceAll('&amp;', '&');
    // Subtitle files often carry kana-only furigana readings in parentheses
    // (栄明(えいめい), １on１(ワンオンワン)) and a speaker label at the start
    // of each line (（大喜）..., -（千夏(ちなつ)）...). Never spoken, and a name
    // left in the chunk makes translations echo "(Name)".
    out = _stripReadingAnnotations(out);
    return out.trim();
  }

  static const _openBrackets = '（(［[【{｛';
  static const _closeBrackets = '）)］]】}｝';

  static bool _isOpenBracket(String c) => _openBrackets.contains(c);
  static bool _isCloseBracket(String c) => _closeBrackets.contains(c);

  /// Index of the closing bracket matching the one at position 0, honouring
  /// nested pairs like （大喜(たいき)）.
  static int? _matchingBracketEnd(String text) {
    var depth = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (_isOpenBracket(c)) {
        depth++;
      } else if (_isCloseBracket(c)) {
        depth--;
        if (depth == 0) return i;
        if (depth < 0) return null;
      }
    }
    return null;
  }

  /// Kana-only parenthetical readings: 栄明(えいめい), 千夏(ちなつ).
  static String _stripReadingAnnotations(String text) =>
      text.replaceAll(RegExp(r'[（(][\u3040-\u30ffー・\s]+[）)]'), '');

  /// Removes speaker labels (and the leading dialogue dash some subs put
  /// before them) from the start of a subtitle line. A line that consists
  /// only of a label becomes empty and is dropped by the caller.
  static String _stripSpeakerLabels(String line) {
    var t = line.trim();
    while (t.isNotEmpty) {
      final first = t[0];
      if (first == '-' || first == '－' || first == '—' || first == '–') {
        final rest = t.substring(1).trimLeft();
        if (rest.isNotEmpty && _isOpenBracket(rest[0])) {
          t = rest;
          continue;
        }
      }
      if (_isOpenBracket(first)) {
        final end = _matchingBracketEnd(t);
        if (end != null) {
          t = t.substring(end + 1).trimLeft();
          continue;
        }
      }
      break;
    }
    return t;
  }

  /// BOM-aware UTF-8/16/32, then strict UTF-8, then the Japanese legacy
  /// encodings common in subtitle files. Mirrors TextTutor's text importer.
  static String decodeText(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x00 &&
        bytes[1] == 0x00 &&
        bytes[2] == 0xFE &&
        bytes[3] == 0xFF) {
      return const Utf32Decoder().convert(bytes);
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xFE &&
        bytes[2] == 0x00 &&
        bytes[3] == 0x00) {
      return const Utf32Decoder().convert(bytes);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return const Utf16Decoder().convert(bytes);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return const Utf16Decoder().convert(bytes);
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3));
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      try {
        return ShiftJISDecoder().convert(bytes);
      } catch (_) {
        try {
          return EucJPDecoder().convert(bytes);
        } catch (_) {
          return utf8.decode(bytes, allowMalformed: true);
        }
      }
    }
  }
}
