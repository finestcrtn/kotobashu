// Local-video player for TextTutor. libmpv (via media_kit) opens the user's
// file directly, exposes its real audio/subtitle tracks for selection and
// renders subtitles itself. Chunk timing mirrors the embedded YouTube player:
// play a chunk's padded range, pause at its end, or watch continuously in view
// mode with the video position driving the visible chunk.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/media_kit_video_controls/media_kit_video_controls.dart';

import '../../core/debug/debug_log.dart';
import 'text_tutor_chunk.dart';
import 'text_tutor_local_video.dart';

class TextTutorLocalVideoPlayer extends StatefulWidget {
  const TextTutorLocalVideoPlayer({
    super.key,
    required this.video,
    required this.activeChunk,
    required this.playNonce,
    this.hidden = false,
    this.obscured = false,
    this.viewMode = false,
    this.autoPlay = false,
    this.onEnded,
    this.onEvent,
    this.onPositionMs,
  });

  final TextTutorLocalVideo video;
  final TextTutorChunk activeChunk;
  final int playNonce;
  final bool hidden;
  final bool obscured;
  final bool viewMode;

  /// False at app startup: a restored video session must not play before
  /// the learner interacts with TextTutor.
  final bool autoPlay;
  final VoidCallback? onEnded;
  final ValueChanged<int>? onPositionMs;
  final ValueChanged<String>? onEvent;

  @override
  State<TextTutorLocalVideoPlayer> createState() =>
      TextTutorLocalVideoPlayerState();
}

class TextTutorLocalVideoPlayerState extends State<TextTutorLocalVideoPlayer> {
  late final Player _player;
  late final VideoController _controller;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<String>? _errorSub;
  bool _ready = false;
  bool _endNotified = false;
  bool _applyingTracks = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    _positionSub = _player.stream.position.listen(_onPosition);
    _completedSub = _player.stream.completed.listen((completed) {
      if (!completed || !mounted || !widget.activeChunk.isTimed) return;
      if (_endNotified) return;
      _endNotified = true;
      widget.onEvent?.call('ended');
      widget.onEnded?.call();
    });
    _errorSub = _player.stream.error.listen((error) {
      if (!mounted) return;
      DebugLog.log('TT-LOCAL', 'player error $error');
      setState(() => _message = 'Could not play this video: $error');
    });
    _open();
  }

  Future<void> _open() async {
    final video = widget.video;
    if (video.filePath.isEmpty) return;
    try {
      await _player.open(
        Media(Uri.file(video.filePath).toString()),
        play: false,
      );
      await _applyTracksWhenReady();
      if (!mounted) return;
      _ready = true;
      if (_message != null) setState(() => _message = null);
      widget.onEvent?.call('videoReady');
      if (widget.autoPlay && !widget.hidden && !widget.obscured) {
        if (widget.viewMode) {
          await _player.play();
        } else {
          await _playActiveChunk();
        }
      } else if (!widget.hidden &&
          !widget.obscured &&
          widget.activeChunk.isTimed) {
        // Restored session before any interaction: show the right chunk's
        // frame without starting playback (no surprise audio on app launch).
        final range = videoPlaybackRange(widget.activeChunk);
        await _player.seek(Duration(milliseconds: range.startMs));
        await _player.pause();
      }
    } catch (e) {
      if (!mounted) return;
      DebugLog.log('TT-LOCAL', 'open failed $e');
      setState(() => _message = 'Could not open this video: $e');
    }
  }

  /// mpv publishes its `track-list` asynchronously after open(), so applying
  /// the chosen audio/subtitle tracks against the immediate state (which still
  /// holds only the synthetic `auto`/`no` entries) silently does nothing.
  Future<void> _applyTracksWhenReady() async {
    final tracks = _player.state.tracks;
    if (tracks.audio.length > 2 || tracks.subtitle.length > 2) {
      await _applyTracks();
      return;
    }
    try {
      await _player.stream.tracks
          .firstWhere((t) => t.audio.length > 2 || t.subtitle.length > 2)
          .timeout(
            const Duration(seconds: 3),
            onTimeout: () => _player.state.tracks,
          );
    } catch (_) {
      // A file with no audio/subtitle tracks: applying nothing is fine.
    }
    await _applyTracks();
  }

  /// Select the audio track and subtitle source chosen in the import dialog.
  /// media_kit's lists begin with the synthetic `auto`/`no` entries, so real
  /// track N is at list position N + 2.
  Future<void> _applyTracks() async {
    if (_applyingTracks) return;
    _applyingTracks = true;
    try {
      final tracks = _player.state.tracks;
      final audioIndex = widget.video.selectedAudioIndex;
      if (audioIndex >= 0 && audioIndex + 2 < tracks.audio.length) {
        await _player.setAudioTrack(tracks.audio[audioIndex + 2]);
      }
      final external = widget.video.subtitleFilePath;
      if (external != null && external.isNotEmpty) {
        // mpv auto-selects an embedded subtitle on open; turn it off so the
        // chosen external track is the only one shown over the video.
        await _player.setSubtitleTrack(SubtitleTrack.no());
        await _player.setSubtitleTrack(
          SubtitleTrack.uri(
            Uri.file(external).toString(),
            title: widget.video.subtitleFileLabel ?? 'External subtitles',
          ),
        );
      } else if (widget.video.subtitleTracks.isNotEmpty) {
        final subtitleIndex = widget.video.selectedSubtitleIndex;
        if (subtitleIndex >= 0 && subtitleIndex + 2 < tracks.subtitle.length) {
          await _player.setSubtitleTrack(tracks.subtitle[subtitleIndex + 2]);
        }
      } else {
        await _player.setSubtitleTrack(SubtitleTrack.no());
      }
      DebugLog.log(
        'TT-LOCAL',
        'tracks audio=${widget.video.selectedAudioIndex} '
            'subtitle=${widget.video.subtitleLabel}',
      );
    } finally {
      _applyingTracks = false;
    }
  }

  void _onPosition(Duration position) {
    if (!mounted || !_ready || !_player.state.playing) return;
    final t = position.inMilliseconds;
    if (widget.viewMode) {
      widget.onPositionMs?.call(t);
      return;
    }
    if (!widget.activeChunk.isTimed || _endNotified) return;
    final range = videoPlaybackRange(widget.activeChunk);
    if (t >= range.endMs - 50) {
      _endNotified = true;
      _player.pause();
      DebugLog.log(
        'TT-VIDEO',
        'local chunk ${widget.activeChunk.index + 1} ended at ${t}ms '
            '(padded end ${range.endMs}ms)',
      );
      widget.onEvent?.call('ended');
      widget.onEnded?.call();
    }
  }

  Future<void> _playActiveChunk() async {
    if (!widget.activeChunk.isTimed) return;
    if (widget.hidden || widget.obscured || !_ready) return;
    final range = videoPlaybackRange(widget.activeChunk);
    _endNotified = false;
    DebugLog.log(
      'TT-VIDEO',
      'local playRange chunk=${widget.activeChunk.index + 1} '
          'start=${range.startMs}ms end=${range.endMs}ms '
          'nonce=${widget.playNonce}',
    );
    await _player.seek(Duration(milliseconds: range.startMs));
    await _player.play();
    widget.onEvent?.call('playing');
  }

  void _resume() {
    if (!_ready) return;
    _endNotified = false;
    _player.play();
  }

  /// Called when the session closes or switches: no audio may keep playing
  /// from a session the user is no longer looking at.
  void stopPlayback() {
    _endNotified = true;
    _player.pause();
  }

  @override
  void didUpdateWidget(covariant TextTutorLocalVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video.filePath != widget.video.filePath) {
      _ready = false;
      _endNotified = false;
      _open();
      return;
    }
    if (oldWidget.obscured != widget.obscured && widget.obscured) {
      _player.pause();
      DebugLog.log('TT-VIDEO', 'local obscured by overlay — paused');
    }
    if (oldWidget.hidden != widget.hidden) {
      if (widget.hidden) {
        _player.pause();
        DebugLog.log('TT-VIDEO', 'local hidden — paused');
      } else if (_ready && !widget.obscured) {
        if (widget.viewMode) {
          _resume();
        } else {
          _playActiveChunk();
        }
      }
    }
    if (!oldWidget.autoPlay && widget.autoPlay && _ready) {
      if (!widget.hidden && !widget.obscured) {
        if (widget.viewMode) {
          _resume();
        } else {
          _playActiveChunk();
        }
      }
      return;
    }
    final trackChanged =
        oldWidget.video.selectedAudioIndex != widget.video.selectedAudioIndex ||
        oldWidget.video.selectedSubtitleIndex !=
            widget.video.selectedSubtitleIndex ||
        oldWidget.video.subtitleFilePath != widget.video.subtitleFilePath;
    if (trackChanged && _ready) {
      _applyTracks().then((_) {
        if (!widget.hidden && !widget.obscured) {
          if (widget.viewMode) {
            _resume();
          } else {
            _playActiveChunk();
          }
        }
      });
      return;
    }
    if (oldWidget.viewMode != widget.viewMode) {
      DebugLog.log('TT-VIDEO', 'local viewMode=${widget.viewMode}');
      if (!_ready || widget.hidden || widget.obscured) return;
      if (widget.viewMode) {
        _resume();
      } else {
        _playActiveChunk();
      }
      return;
    }
    final chunkChanged =
        oldWidget.activeChunk.index != widget.activeChunk.index ||
        oldWidget.activeChunk.startMs != widget.activeChunk.startMs ||
        oldWidget.activeChunk.endMs != widget.activeChunk.endMs;
    final nonceChanged = oldWidget.playNonce != widget.playNonce;
    if (!_ready || widget.hidden || widget.obscured) return;
    if (widget.viewMode) {
      // View mode: chunk changes come from the video, so never seek on them.
      if (nonceChanged) _playActiveChunk();
    } else if (chunkChanged || nonceChanged) {
      _playActiveChunk();
    }
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _completedSub?.cancel();
    _errorSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  /// media_kit's default white control buttons vanish against the app's light
  /// theme in fullscreen; keep them legible in both brightness modes.
  Widget _themedControls(BuildContext context, Widget video) {
    // Always dark controls on a light bar, regardless of app theme. Switching
    // light <-> dark mid-run could leave the native player showing white-on-
    // white; fixed colors make the controls legible in every theme.
    const button = Colors.black87;
    const backdrop = Color(0x99FFFFFF);
    return MaterialVideoControlsTheme(
      normal: MaterialVideoControlsThemeData(
        buttonBarButtonColor: button,
        backdropColor: backdrop,
      ),
      fullscreen: MaterialVideoControlsThemeData(
        buttonBarButtonColor: button,
        backdropColor: backdrop,
      ),
      child: MaterialDesktopVideoControlsTheme(
        normal: MaterialDesktopVideoControlsThemeData(
          buttonBarButtonColor: button,
        ),
        fullscreen: MaterialDesktopVideoControlsThemeData(
          buttonBarButtonColor: button,
        ),
        child: video,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          Offstage(
            offstage: widget.obscured,
            child: _themedControls(context, Video(controller: _controller)),
          ),
          if (_message != null)
            Positioned.fill(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    _message!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
