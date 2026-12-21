// Embedded YouTube player for TextTutor video sessions.
//
// The official YouTube IFrame Player API is hosted from a tiny loopback HTTP
// server and shown in the app's cross-platform web view (Android, Linux,
// Windows, macOS). Serving it from http://127.0.0.1:<port> gives the embed a
// real origin/Referer (otherwise YouTube shows "Error 153" in a WebView) while
// playback still happens in YouTube's own player — no stream extraction.
//
// The video is loaded once and each chunk is played by seeking to its start;
// a Dart-side poll pauses precisely at the chunk's end. This avoids reloading
// on every chunk and works even when WebKit throttles page timers.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_all/webview_all.dart';

import '../../core/debug/debug_log.dart';
import 'text_tutor_chunk.dart';

class TextTutorVideoPlayer extends StatefulWidget {
  const TextTutorVideoPlayer({
    super.key,
    required this.videoId,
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

  final String videoId;

  /// The chunk currently open. Its start/end timestamps are played.
  final TextTutorChunk activeChunk;

  /// Incremented by the Replay chunk button to replay the same range.
  final int playNonce;

  /// The user hid the video section to focus on the text. Playback pauses and
  /// polling stops; showing it again plays the active chunk.
  final bool hidden;

  /// A Flutter overlay (the word-lookup popup) is open. The native web view is
  /// taken off-screen so the popup is never covered by the video layer, while
  /// the player state is preserved.
  final bool obscured;

  /// View mode: video plays continuously without pausing at chunk ends, and
  /// playback position drives the active chunk. Auto study tools are handled
  /// by the page (which disables its auto actions while this is true).
  final bool viewMode;

  /// False at app startup: a restored session must not play before the user
  /// interacts with TextTutor.
  final bool autoPlay;

  final VoidCallback? onEnded;

  /// View-mode callback: current video position in milliseconds.
  final ValueChanged<int>? onPositionMs;

  /// Optional diagnostics/test hook: receives `videoReady`, `playing`,
  /// `playError` and `ended` events from the player page.
  final ValueChanged<String>? onEvent;

  @override
  State<TextTutorVideoPlayer> createState() => TextTutorVideoPlayerState();
}

class TextTutorVideoPlayerState extends State<TextTutorVideoPlayer> {
  late final WebViewController _controller;
  HttpServer? _server;
  bool _videoReady = false;
  bool _endNotified = false;
  bool _polling = false;
  Timer? _pollTimer;
  Object? _lastState;
  String? _message;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController(
      mediaPlaybackPolicy: WebViewMediaPlaybackPolicy.allowWithoutUserGesture,
    );
    _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    _controller.setMediaPlaybackRequiresUserGesture(false);
    _controller.addJavaScriptChannel(
      'FlutterVideo',
      onMessageReceived: _onMessage,
    );
    _controller.setNavigationDelegate(
      NavigationDelegate(
        onPageStarted: (_) {
          _videoReady = false;
        },
        onWebResourceError: (error) {
          DebugLog.log('TT-VIDEO', 'resource error ${error.description}');
          if (!mounted || error.isForMainFrame == false) return;
          setState(
            () => _message = 'Could not load the video: ${error.description}',
          );
        },
      ),
    );
    _startServerAndLoad();
  }

  Future<void> _startServerAndLoad() async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      DebugLog.log('TT-VIDEO', 'loopback server port=${server.port}');
      if (!mounted) {
        await server.close(force: true);
        return;
      }
      _server = server;
      server.listen(_serve);
      final url = 'http://127.0.0.1:${server.port}/player';
      DebugLog.log('TT-VIDEO', 'loading $url video=${widget.videoId}');
      await _controller.loadRequest(Uri.parse(url));
    } catch (e) {
      if (!mounted) return;
      setState(() => _message = 'Could not start the video player: $e');
    }
  }

  Future<void> _serve(HttpRequest request) async {
    if (request.uri.path != '/player') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final html = _playerPage(widget.videoId);
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType('text', 'html', charset: 'utf-8')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..write(html);
    await request.response.close();
  }

  void _onMessage(JavaScriptMessage message) {
    Map<String, dynamic> data;
    try {
      data = jsonDecode(message.message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final type = data['type'] as String? ?? '';
    if (type != 'state' && type != 'playing') {
      DebugLog.log('TT-VIDEO', 'event ${message.message}');
    }
    if (type.isNotEmpty) widget.onEvent?.call(type);
    switch (type) {
      case 'videoReady':
        _videoReady = true;
        if (!widget.hidden) {
          _startPolling();
          if (!widget.obscured && widget.autoPlay) {
            if (widget.viewMode) {
              _resumeVideo();
            } else {
              _playActiveChunk();
            }
          } else if (!widget.obscured) {
            _seekActiveChunk();
          }
        }
      case 'playing':
        if (mounted && _message != null) setState(() => _message = null);
      case 'playError':
        if (mounted) {
          setState(() => _message = 'Tap the video to start playback.');
        }
    }
  }

  /// Dart-side poll (150 ms) so pausing at the chunk end never depends on page
  /// timers, which WebViews may throttle.
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      _pollOnce();
    });
  }

  Future<void> _pollOnce() async {
    if (_polling || !_videoReady || !mounted) return;
    _polling = true;
    try {
      final raw = await _controller.runJavaScriptReturningResult(
        'window.__ttTick ? window.__ttTick() : ""',
      );
      final json = _jsString(raw);
      if (json.isEmpty) return;
      final data = jsonDecode(json) as Map<String, dynamic>;
      final t = (data['t'] as num?)?.toDouble() ?? 0;
      final state = (data['st'] as num?)?.toInt() ?? -1;
      if (data['st'] != _lastState) {
        _lastState = data['st'];
        DebugLog.log('TT-VIDEO', 'state=$state t=${t.toStringAsFixed(2)}');
      }
      if (widget.viewMode) {
        widget.onPositionMs?.call((t * 1000).round());
      } else {
        final range = videoPlaybackRange(widget.activeChunk);
        if (!_endNotified && widget.activeChunk.isTimed) {
          final endSec = range.endMs / 1000;
          if (t >= endSec - 0.05) {
            _endNotified = true;
            await _controller.runJavaScript(
              'window.__ttPause && window.__ttPause();',
            );
            DebugLog.log(
              'TT-VIDEO',
              'chunk ${widget.activeChunk.index + 1} ended at '
                  '${t.toStringAsFixed(2)}s (padded end ${range.endMs}ms)',
            );
            widget.onEvent?.call('ended');
            widget.onEnded?.call();
          } else if (state == 0 && t > 0.2) {
            // Natural end of the whole video while the chunk was playing.
            _endNotified = true;
            widget.onEvent?.call('ended');
            widget.onEnded?.call();
          }
        }
      }
    } catch (_) {
      // Ignore transient JS errors while the page is navigating.
    } finally {
      _polling = false;
    }
  }

  /// Android returns JS strings JSON-encoded; other platforms return raw text.
  static String _jsString(Object? raw) {
    if (raw is! String) return raw?.toString() ?? '';
    if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is String) return decoded;
      } catch (_) {}
    }
    return raw;
  }

  void _resumeVideo() {
    _controller.runJavaScript('window.__ttResume && window.__ttResume();');
  }

  void _playActiveChunk() {
    if (!widget.activeChunk.isTimed) return;
    if (widget.hidden || widget.obscured) return;
    final range = videoPlaybackRange(widget.activeChunk);
    final start = (range.startMs / 1000).toStringAsFixed(3);
    _endNotified = false;
    DebugLog.log(
      'TT-VIDEO',
      'playRange chunk=${widget.activeChunk.index + 1} '
          'start=${range.startMs}ms end=${range.endMs}ms '
          '(cue ${widget.activeChunk.startMs}-${widget.activeChunk.endMs}) '
          'nonce=${widget.playNonce}',
    );
    _controller.runJavaScript(
      'window.__ttPlayChunk && window.__ttPlayChunk($start);',
    );
  }

  /// Moves the playhead to the active chunk's start without playing: used
  /// when a restored session opens before the learner interacts with it.
  void _seekActiveChunk() {
    if (!widget.activeChunk.isTimed) return;
    final range = videoPlaybackRange(widget.activeChunk);
    final start = (range.startMs / 1000).toStringAsFixed(3);
    _controller.runJavaScript(
      'window.__ttSeekChunk && window.__ttSeekChunk($start);',
    );
  }

  @override
  void didUpdateWidget(covariant TextTutorVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId) {
      _videoReady = false;
      _endNotified = false;
      _controller.loadRequest(
        Uri.parse('http://127.0.0.1:${_server?.port ?? 0}/player'),
      );
      return;
    }
    if (!oldWidget.autoPlay && widget.autoPlay && _videoReady) {
      if (!widget.hidden && !widget.obscured) {
        if (widget.viewMode) {
          _resumeVideo();
        } else {
          _playActiveChunk();
        }
      }
      return;
    }
    if (oldWidget.obscured != widget.obscured && widget.obscured) {
      _controller.runJavaScript('window.__ttPause && window.__ttPause();');
      DebugLog.log('TT-VIDEO', 'obscured by overlay — paused');
    }
    if (oldWidget.hidden != widget.hidden) {
      if (widget.hidden) {
        _pollTimer?.cancel();
        _controller.runJavaScript('window.__ttPause && window.__ttPause();');
        DebugLog.log('TT-VIDEO', 'hidden — paused');
      } else if (_videoReady && !widget.obscured) {
        _startPolling();
        if (!widget.autoPlay) return;
        if (widget.viewMode) {
          _resumeVideo();
        } else {
          _playActiveChunk();
        }
      }
    }
    final chunkChanged =
        oldWidget.activeChunk.index != widget.activeChunk.index ||
        oldWidget.activeChunk.startMs != widget.activeChunk.startMs ||
        oldWidget.activeChunk.endMs != widget.activeChunk.endMs;
    final nonceChanged = oldWidget.playNonce != widget.playNonce;
    if (oldWidget.viewMode != widget.viewMode) {
      DebugLog.log('TT-VIDEO', 'viewMode=${widget.viewMode}');
      if (!widget.hidden &&
          !widget.obscured &&
          _videoReady &&
          !(_pollTimer?.isActive ?? false)) {
        _startPolling();
      }
      if (widget.autoPlay) {
        if (widget.viewMode) {
          if (_videoReady && !widget.hidden && !widget.obscured) {
            _resumeVideo();
          }
        } else if (_videoReady && !widget.hidden && !widget.obscured) {
          _playActiveChunk();
        }
      }
      return;
    }
    if (_videoReady && !widget.hidden && !widget.obscured && widget.autoPlay) {
      if (widget.viewMode) {
        // In view mode, activeChunk changes come FROM the video position, so
        // they must not seek. Only explicit triggers (Replay / manual chunk
        // arrows bump the nonce) start the chunk's range.
        if (nonceChanged) {
          if (!(_pollTimer?.isActive ?? false)) _startPolling();
          _playActiveChunk();
        }
      } else if (chunkChanged || nonceChanged) {
        if (!(_pollTimer?.isActive ?? false)) _startPolling();
        _playActiveChunk();
      }
    }
  }

  /// Stops playback immediately (session switch / close). The loaded page is
  /// kept alive so showing the video again can resume without reloading.
  void stopPlayback() {
    _pollTimer?.cancel();
    DebugLog.log('TT-VIDEO', 'stopPlayback');
    try {
      _controller.runJavaScript('window.__ttStop && window.__ttStop();');
    } catch (_) {}
  }

  @override
  void dispose() {
    stopPlayback();
    _server?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Column(
        children: [
          Expanded(
            child: Offstage(
              offstage: widget.obscured,
              child: WebViewWidget(controller: _controller),
            ),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                _message!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}

String _playerPage(String videoId) {
  return '''
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <style>
    html, body { margin: 0; padding: 0; height: 100%; background: #000; overflow: hidden; }
    #player { width: 100%; height: 100%; }
  </style>
  <script src="https://www.youtube.com/iframe_api"></script>
</head>
<body>
  <div id="player"></div>
  <script>
    var player = null;
    var ready = false;
    var pendingStart = null;
    function post(obj) {
      try {
        if (window.FlutterVideo && window.FlutterVideo.postMessage) {
          window.FlutterVideo.postMessage(JSON.stringify(obj));
        }
      } catch (e) {}
    }
    function hideCaptions() {
      try { player.unloadModule('captions'); } catch (e) {}
      try { player.unloadModule('cc'); } catch (e) {}
      try { player.setOption('captions', 'track', {}); } catch (e) {}
    }
    function onYouTubeIframeAPIReady() {
      player = new YT.Player('player', {
        width: '100%',
        height: '100%',
        videoId: '$videoId',
        playerVars: {
          playsinline: 1,
          controls: 1,
          rel: 0,
          modestbranding: 1,
          enablejsapi: 1,
          cc_load_policy: 0,
          iv_load_policy: 3,
          fs: 1,
          origin: window.location.origin
        },
        events: {
          onReady: function () {
            ready = true;
            hideCaptions();
            post({type: 'videoReady'});
            if (pendingStart !== null) {
              var s = pendingStart;
              pendingStart = null;
              window.__ttPlayChunk(s);
            }
          },
          onStateChange: function (e) {
            if (e.data === 1 || e.data === 5) hideCaptions();
            post({type: 'state', state: e.data});
          },
          onError: function (e) {
            post({type: 'playError', message: 'YouTube error ' + e.data});
          }
        }
      });
    }
    window.__ttPlayChunk = function (start) {
      if (!ready || !player) {
        pendingStart = start;
        return;
      }
      hideCaptions();
      try { player.seekTo(start, true); } catch (e) {}
      try { player.playVideo(); } catch (e) {}
      post({type: 'playing', start: start});
    };
    window.__ttPause = function () {
      try { player.pauseVideo(); } catch (e) {}
    };
    window.__ttSeekChunk = function (start) {
      if (!ready || !player) return;
      hideCaptions();
      try { player.seekTo(start, true); } catch (e) {}
      try { player.pauseVideo(); } catch (e) {}
    };
    window.__ttResume = function () {
      try {
        if (ready && player) player.playVideo();
      } catch (e) {}
    };
    window.__ttStop = function () {
      try {
        if (ready && player && player.stopVideo) player.stopVideo();
      } catch (e) {}
    };
    window.__ttTick = function () {
      try {
        var st = (player && player.getPlayerState) ? player.getPlayerState() : -1;
        var t = (player && player.getCurrentTime) ? player.getCurrentTime() : 0;
        return JSON.stringify({t: t, st: st});
      } catch (e) {
        return JSON.stringify({t: 0, st: -1});
      }
    };
  </script>
</body>
</html>
''';
}
