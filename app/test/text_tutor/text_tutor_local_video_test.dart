// Local-video import: subtitle parsing (SRT/VTT/ASS drawings), session
// persistence and cue-to-chunk grouping. No native player or FFmpeg needed.
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_chunk.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_local_video.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_session.dart';

void main() {
  test('production cue loader matches the page seam signature', () {
    // Regression: the static method used named parameters while the page and
    // its test seam call it positionally, which only failed at runtime.
    TextTutorCueLoader loader = TextTutorLocalVideoService.loadCues;
    expect(loader, isA<Function>());
  });

  test('external subtitle selection is not treated as an embedded stream', () {
    expect(TextTutorLocalVideoService.embeddedIndexFor(-1), isNull);
    expect(TextTutorLocalVideoService.embeddedIndexFor(null), isNull);
    expect(TextTutorLocalVideoService.embeddedIndexFor(0), 0);
    expect(TextTutorLocalVideoService.embeddedIndexFor(2), 2);
  });

  group('subtitle parsing', () {
    test('parses SubRip with BOM, multi-line cues and comma timestamps', () {
      final cues = TextTutorLocalVideoService.parseSrt(
        '\uFEFF1\n00:00:17,016 --> 00:00:20,687\n（ノイズのような音）\n\n'
        '2\n00:00:20,770 --> 00:00:23,440\n決めた\n行った。\n\n',
      );
      expect(cues.length, 2);
      expect(cues.first.startMs, 17016);
      expect(cues.first.endMs, 20687);
      expect(cues.first.text, '（ノイズのような音）');
      expect(cues.last.text, '決めた\n行った。');
      expect(cues.last.startMs, 20770);
    });

    test('parses WebVTT headers, cue ids and position settings', () {
      final cues = TextTutorLocalVideoService.parseSrt(
        'WEBVTT - exported\n\n'
        'cue-1\n00:01.500 --> 00:03.000 align:start line:0%\nHello there\n\n'
        '00:03.200 --> 00:04.000\nSecond line\n',
      );
      expect(cues.length, 2);
      expect(cues.first.startMs, 1500);
      expect(cues.first.endMs, 3000);
      expect(cues.first.text, 'Hello there');
      expect(cues.last.startMs, 3200);
    });

    test('strips formatting and drops ASS drawing-only cues', () {
      final cues = TextTutorLocalVideoService.parseSrt(
        '1\n00:01:25,940 --> 00:01:25,980\n'
        '<font size="75">{=3}{\\an5}m 0 0 l 100 0 100 100 0 100</font>\n\n'
        '2\n00:01:26,000 --> 00:01:28,000\n'
        '<font face="Trebuchet MS">{=0}<b>こんにちは</b></font>\n\n',
      );
      expect(cues.length, 1);
      expect(cues.single.text, 'こんにちは');
      expect(cues.single.startMs, 86000);
    });

    test('drops real FFmpeg ASS drawing cues from an embedded track', () {
      // Verbatim shape of `ffmpeg -map 0:s:0 -c:s srt` output from the
      // Blue Box test file: ASS vector drawings are emitted as fake SRT cues.
      final cues = TextTutorLocalVideoService.parseSrt(
        '1\n00:01:25,940 --> 00:01:25,980\n'
        '<font size="75">{=3}{\\an5}<font color="#213440">'
        'm 0 0 l 100 0 100 100 0 100</font></font>\n\n'
        '2\n00:01:25,940 --> 00:01:25,980\n'
        '<font face="BrushType">{=0}{\\an8}<font size="33">'
        'Частная старшая\nшкола Эймэй</font></font>\n\n',
      );
      expect(cues.length, 1);
      expect(cues.single.text, 'Частная старшая\nшкола Эймэй');
      expect(cues.single.startMs, 85940);
    });

    test('strips speaker labels, furigana and standalone sound cues', () {
      final cues = TextTutorLocalVideoService.parseSrt(
        '1\n00:00:01,000 --> 00:00:03,000\n（大喜）会いたい人が\n\n'
        '2\n00:00:04,000 --> 00:00:06,000\n（千夏）ごめんね\nエルボーパスの練習してて\n\n'
        '3\n00:00:07,000 --> 00:00:09,000\n-（大喜）くううっ\n-（千夏(ちなつ)）大丈夫？\n\n'
        '4\n00:00:10,000 --> 00:00:11,000\n（荒い息）\n\n'
        '5\n00:00:12,000 --> 00:00:14,000\n我が栄明(えいめい)中学高等学校は\n\n'
        '6\n00:00:15,000 --> 00:00:16,000\n（大喜）\nあっ！\n',
      );
      expect(cues.map((c) => c.text).toList(), [
        '会いたい人が',
        'ごめんね\nエルボーパスの練習してて',
        'くううっ\n大丈夫？',
        '（荒い息）',
        '我が栄明中学高等学校は',
        'あっ！',
      ]);
    });

    test('empty input yields no cues', () {
      expect(TextTutorLocalVideoService.parseSrt(''), isEmpty);
      expect(TextTutorLocalVideoService.parseSrt('no timings here'), isEmpty);
    });
  });

  test('media track label keeps title, language and codec', () {
    final track = TextTutorMediaTrack(
      index: 1,
      kind: TextTutorMediaTrackKind.audio,
      title: 'AniLibria',
      language: 'jpn',
      codec: 'eac3',
    );
    expect(track.label, 'AniLibria · jpn · eac3');
  });

  test('local video and its tracks survive JSON round trip', () {
    final video = TextTutorLocalVideo(
      filePath: '/videos/episode.mkv',
      title: 'episode.mkv',
      cues: const [
        TextTutorCue(text: '最初の文です。', startMs: 1000, endMs: 3000),
        TextTutorCue(text: '次の文です。', startMs: 3100, endMs: 5000),
      ],
      audioTracks: const [
        TextTutorMediaTrack(
          index: 0,
          kind: TextTutorMediaTrackKind.audio,
          language: 'rus',
        ),
        TextTutorMediaTrack(
          index: 1,
          kind: TextTutorMediaTrackKind.audio,
          language: 'jpn',
          isDefault: true,
        ),
      ],
      subtitleTracks: const [
        TextTutorMediaTrack(
          index: 0,
          kind: TextTutorMediaTrackKind.subtitle,
          language: 'jpn',
          codec: 'ass',
        ),
      ],
      selectedAudioIndex: 1,
      selectedSubtitleIndex: 0,
    );
    final round = TextTutorLocalVideo.fromJson(video.toJson());
    expect(round.filePath, '/videos/episode.mkv');
    expect(round.cues.length, 2);
    expect(round.audioTracks.length, 2);
    expect(round.subtitleTracks.single.codec, 'ass');
    expect(round.selectedAudioIndex, 1);
    expect(round.subtitleLabel, 'jpn · ass');
    expect(round.usesExternalSubtitle, isFalse);
  });

  test('loading an old saved session cleans speaker names from cues', () {
    final video = TextTutorLocalVideo.fromJson({
      'filePath': '/videos/episode.mkv',
      'title': 'episode',
      'cues': [
        {'text': '（大喜）会いたい人が', 'startMs': 0, 'endMs': 1000},
        {'text': '（荒い息）', 'startMs': 1100, 'endMs': 2000},
      ],
    });
    expect(video.cues.map((c) => c.text).toList(), ['会いたい人が', '（荒い息）']);
  });

  test('external subtitle path is preserved in JSON', () {
    final video = TextTutorLocalVideo(
      filePath: '/videos/episode.mkv',
      title: 'episode',
      cues: const [TextTutorCue(text: 'テスト', startMs: 0, endMs: 1000)],
      subtitleFilePath: '/subs/episode.srt',
      subtitleFileLabel: 'episode.srt',
    );
    final round = TextTutorLocalVideo.fromJson(video.toJson());
    expect(round.usesExternalSubtitle, isTrue);
    expect(round.subtitleFilePath, '/subs/episode.srt');
    expect(round.subtitleLabel, 'episode.srt');
  });

  test('session derives timed chunks from local cues', () {
    final session = TextTutorSession(
      id: 'local1',
      title: 'episode',
      text: '',
      createdAt: 0,
      chunkSize: TextTutorChunkSize.small,
      localVideo: TextTutorLocalVideo(
        filePath: '/videos/episode.mkv',
        title: 'episode',
        cues: const [
          TextTutorCue(text: '最初の文。', startMs: 1000, endMs: 4000),
          TextTutorCue(text: '次の文。', startMs: 5000, endMs: 9000),
        ],
      ),
    );
    expect(session.hasMedia, isTrue);
    expect(session.chunks.length, 2);
    expect(session.chunks.first.startMs, 1000);
    expect(session.chunks.last.endMs, 9000);
    expect(session.chunks.first.isTimed, isTrue);
  });

  test('session JSON keeps both YouTube and local media distinct', () {
    final session = TextTutorSession(
      id: 'local2',
      title: 'episode',
      text: '',
      createdAt: 0,
      localVideo: TextTutorLocalVideo(
        filePath: '/videos/episode.mkv',
        title: 'episode',
        cues: const [TextTutorCue(text: 'テスト', startMs: 0, endMs: 1000)],
      ),
    );
    final round = TextTutorSession.fromJson(session.toJson());
    expect(round.video, isNull);
    expect(round.localVideo, isNotNull);
    expect(round.localVideo!.filePath, '/videos/episode.mkv');
    expect(round.hasMedia, isTrue);
  });
}
