import 'dart:async';

import 'package:flutter/services.dart';

import '../platform/app_platform.dart';

/// Minimal Android logcat bridge for runtime facts that matter when diagnosing
/// the on-device model. It deliberately sends only fixed event labels and
/// numeric engine metrics—never prompts, completions, or tool arguments.
class AndroidRuntimeDiagnostics {
  AndroidRuntimeDiagnostics._();

  static const MethodChannel _channel = MethodChannel('kotoba/llm_diagnostics');

  static void log(String event) {
    if (!AppPlatform.isAndroid) return;
    unawaited(_send(event));
  }

  static Future<void> _send(String event) async {
    try {
      await _channel.invokeMethod<void>('event', {'message': event});
    } catch (_) {
      // Logging must never affect model startup or a response.
    }
  }
}
