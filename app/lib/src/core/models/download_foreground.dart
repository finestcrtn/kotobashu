import 'dart:async';

import 'package:flutter/services.dart';

import '../platform/app_platform.dart';
import 'model_downloader.dart' show DownloadProgress;

/// Keeps a long download running while the Android app is backgrounded, the
/// screen is locked, or the user switches away.
///
/// Android freezes background apps and suspends the CPU when the screen goes
/// off, which is why a 2.6 GB model download stopped the moment the user left
/// the app. A foreground service (with a partial wake lock) keeps this process
/// at foreground priority and stops the CPU from sleeping; the transfer keeps
/// running in Dart exactly as before, so resume, retry and SHA-256 verification
/// are unchanged.
///
/// It also owns the progress notification, so users can check the download
/// without reopening the app.
///
/// **Desktop is a no-op.** There is no service to start, and every method
/// returns immediately, so the same call sites work on all platforms.
class DownloadForeground {
  DownloadForeground._();

  static const MethodChannel _channel = MethodChannel(
    'kotoba/download_service',
  );

  static bool _active = false;
  static String _title = 'Downloading';
  static int _total = 0;
  static int _lastSentAt = 0;
  static int _lastPercent = -1;

  /// Starts the notification, or retitles it when a batch moves on to its next
  /// file. Safe to call once per file: the service is started exactly once, so
  /// a later item cannot attempt a foreground-service start while the app is
  /// already in the background (Android forbids that).
  static Future<void> start(String title, {int totalBytes = 0}) async {
    if (!AppPlatform.isAndroid) return;
    if (_active) {
      _title = title;
      _total = totalBytes;
      _lastSentAt = 0;
      _lastPercent = -1;
      await _safe(
        () => _channel.invokeMethod<void>('progress', {
          'received': 0,
          'total': totalBytes,
          'title': title,
        }),
      );
      return;
    }
    _active = true;
    _title = title;
    _total = totalBytes;
    _lastSentAt = 0;
    _lastPercent = -1;
    await _safe(
      () => _channel.invokeMethod<void>('start', {
        'title': title,
        'total': totalBytes,
      }),
    );
  }

  /// Mirrors one progress sample. Throttled to roughly one notification update
  /// per second — the bytes-per-second figure jitters far faster than a
  /// notification can usefully redraw.
  static void update(DownloadProgress progress) {
    if (!_active || !AppPlatform.isAndroid) return;
    final total = progress.total > 0 ? progress.total : _total;
    final percent = total > 0 ? (progress.received * 100 ~/ total) : -1;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (percent == _lastPercent && now - _lastSentAt < 1000) return;
    if (now - _lastSentAt < 700) return;
    _lastPercent = percent;
    _lastSentAt = now;
    unawaited(
      _safe(
        () => _channel.invokeMethod<void>('progress', {
          'received': progress.received,
          'total': total,
          'title': _title,
        }),
      ),
    );
  }

  /// Removes the notification and releases the foreground service. Call this
  /// in a `finally`, so a failed or cancelled download cannot leave the app
  /// pinned in the foreground.
  static Future<void> stop() async {
    if (!_active) return;
    _active = false;
    if (!AppPlatform.isAndroid) return;
    await _safe(() => _channel.invokeMethod<void>('stop'));
  }

  /// A notification failure must never fail the download or mask its real
  /// error, so platform errors are swallowed here (and logged by the caller's
  /// own progress handling if it matters).
  static Future<void> _safe(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
      // Missing plugin in tests, service killed by the OS, permission denied —
      // the transfer is unaffected, which is the requirement.
    }
  }
}
