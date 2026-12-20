// Embedded YouTube player for TextTutor video sessions.
//
// The official YouTube IFrame Player API is hosted from a tiny loopback HTTP
// server and shown in the app's cross-platform web view (Android, Linux,
// Windows, macOS). Serving it from http://127.0.0.1:<port> gives the embed a
// real origin/Referer (otherwise YouTube shows "Error 153" in a WebView) while
// playback still happens in YouTube's own player — no stream extraction.
//
// A thin script drives the player: play from a chunk's start timestamp, pause
// at its end, and replay the same range.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:webview_all/webview_all.dart';

import 'text_tutor_chunk.dart';

class TextTutorVideoPlayer extends StatefulWidget {
  const TextTutorVideoPlayer({
    super.key,
    required this.videoId,
    required this.activeChunk,
    required this.playNonce,
    this.onEnded,
    this.onEvent,
  });

  final String videoId;

  /// The chunk currently open. Its start/end timestamps are played.
  final TextTutorChunk activeChunk;

  /// Incremented by the Replay chunk button to replay the same range.
  final int playNonce;

  final VoidCallback? onEnded;

  /// Optional diagnostics/test hook: receives `videoReady`, `playing`,
  /// `playError` and `ended` events from the player page.
  final ValueChanged<String>? onEvent;

  @override
  State<TextTutorVideoPlayer> createState() => _TextTutorVideoPlayerState();
}

class _TextTutorVideoPlayerState extends State<TextTutorVideoPlayer> {
  late final WebViewController _controller;
  HttpServer? _server;
  bool _videoReady = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController(
      mediaPlaybackPolicy: WebViewMediaPlaybackPolicy.allowWithoutUserGesture,
    );
    _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    _controller.setUserAgent(_userAgent());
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
      if (!mounted) {
        await server.close(force: true);
        return;
      }
      _server = server;
      server.listen(_serve);
      final url = 'http://127.0.0.1:${server.port}/player';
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

  static String _userAgent() {
    // A clean Chrome UA avoids "browser not supported" embeds inside WebViews.
    return 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
  }

  void _onMessage(JavaScriptMessage message) {
    Map<String, dynamic> data;
    try {
      data = jsonDecode(message.message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final type = data['type'] as String? ?? '';
    if (type.isNotEmpty) widget.onEvent?.call(type);
    switch (type) {
      case 'videoReady':
        _videoReady = true;
        _playActiveChunk();
      case 'playing':
        if (mounted && _message != null) setState(() => _message = null);
      case 'playError':
        if (mounted) {
          setState(() => _message = 'Tap the video to start playback.');
        }
      case 'ended':
        widget.onEnded?.call();
    }
  }

  void _playActiveChunk() {
    final startMs = widget.activeChunk.startMs;
    final endMs = widget.activeChunk.endMs;
    if (startMs == null || endMs == null) return;
    final start = (startMs / 1000).toStringAsFixed(3);
    final end = (endMs / 1000).toStringAsFixed(3);
    _controller.runJavaScript(
      'window.__ttPlayRange && window.__ttPlayRange($start, $end);',
    );
  }

  @override
  void didUpdateWidget(covariant TextTutorVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId) {
      _videoReady = false;
      _controller.loadRequest(
        Uri.parse('http://127.0.0.1:${_server?.port ?? 0}/player'),
      );
      return;
    }
    final chunkChanged =
        oldWidget.activeChunk.index != widget.activeChunk.index ||
        oldWidget.activeChunk.startMs != widget.activeChunk.startMs ||
        oldWidget.activeChunk.endMs != widget.activeChunk.endMs;
    if ((chunkChanged || oldWidget.playNonce != widget.playNonce) &&
        _videoReady) {
      _playActiveChunk();
    }
  }

  @override
  void dispose() {
    _server?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Column(
        children: [
          Expanded(child: WebViewWidget(controller: _controller)),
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
    var pending = null;
    var rangeStart = 0;
    var rangeEnd = 0;
    function post(obj) {
      try {
        if (window.FlutterVideo && window.FlutterVideo.postMessage) {
          window.FlutterVideo.postMessage(JSON.stringify(obj));
        }
      } catch (e) {}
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
            post({type: 'videoReady'});
            if (pending) {
              var p = pending;
              pending = null;
              window.__ttPlayRange(p[0], p[1]);
            }
          },
          onStateChange: function (e) {
            post({type: 'state', state: e.data});
            if ((e.data === 0 || e.data === 2) && rangeEnd > 0) {
              try {
                if (player.getCurrentTime() >= rangeEnd - 0.3) {
                  rangeEnd = 0;
                  post({type: 'ended'});
                }
              } catch (err) {}
            }
          },
          onError: function (e) { post({type: 'playError', message: 'YouTube error ' + e.data}); }
        }
      });
    }
    window.__ttPlayRange = function (start, end) {
      rangeStart = start;
      rangeEnd = end;
      if (!ready || !player) {
        pending = [start, end];
        return;
      }
      try {
        player.loadVideoById({
          videoId: '$videoId',
          startSeconds: start,
          endSeconds: end
        });
      } catch (e) {
        try { player.seekTo(start, true); player.playVideo(); } catch (e2) {}
      }
      post({type: 'playing', start: start, end: end});
    };
  </script>
</body>
</html>
''';
}
