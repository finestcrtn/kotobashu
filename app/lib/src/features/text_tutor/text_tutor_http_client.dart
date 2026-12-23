// HTTP client for TextTutor's external requests (YouTube transcripts, oEmbed
// titles, web-page imports).
//
// Dart's default `HttpClient.findProxy` returns DIRECT, so a macOS VPN that
// works through System Settings' HTTP/HTTPS/SOCKS proxy is ignored by pure-Dart
// requests even though WKWebView and Safari use it. WKWebView plays the video,
// but transcript fetching fails with "could not fetch subtitles" on ISPs that
// block YouTube. Read the active system proxy instead of assuming DIRECT.
library;

import 'dart:io' as io;

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../core/debug/debug_log.dart';
import 'system_http_client.dart';

class TextTutorHttpClient {
  TextTutorHttpClient._();

  /// Creates a client that respects the OS proxy configuration.
  /// Caller owns it and should [http.Client.close] when done.
  static http.Client create() {
    // Under `flutter test` there is no native MethodChannel; use the pure-Dart
    // client there so local test servers keep working.
    if (io.Platform.isMacOS &&
        io.Platform.environment['FLUTTER_TEST'] != 'true') {
      return SystemHttpClient();
    }
    final client = io.HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    client.findProxy = proxyFor;
    return IOClient(client);
  }

  /// Dart `HttpClient.findProxy` callback.
  static String proxyFor(Uri uri, {Map<String, String>? systemProxy}) {
    final host = uri.host.toLowerCase();
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host.endsWith('.local')) {
      return 'DIRECT';
    }
    if (io.Platform.isMacOS) {
      final proxy = _macSystemProxy(uri, systemProxy ?? _readMacProxySettings());
      if (proxy != null) return proxy;
    }
    return io.HttpClient.findProxyFromEnvironment(uri);
  }

  static String? _macSystemProxy(Uri uri, Map<String, String> map) {
    final secure = uri.scheme == 'https';
    final httpEnabled = _flag(map['HTTPEnable']);
    final httpsEnabled = _flag(map['HTTPSEnable']);
    final socksEnabled = _flag(map['SOCKSEnable']);

    // macOS HTTPSProxy is an HTTP CONNECT proxy, so Dart uses PROXY for it.
    if (secure && httpsEnabled) {
      final p = _proxyString(map['HTTPSProxy'], map['HTTPSPort']);
      if (p != null) return p;
    }
    if (httpEnabled) {
      final p = _proxyString(map['HTTPProxy'], map['HTTPPort']);
      if (p != null) return p;
    }
    if (socksEnabled) {
      final p = _proxyString(
        map['SOCKSProxy'],
        map['SOCKSPort'],
        scheme: 'SOCKS5',
      );
      if (p != null) return p;
    }
    if (_flag(map['ProxyAutoConfigEnable'])) {
      DebugLog.log(
        'TT-HTTP',
        'system proxy is PAC (${map['ProxyAutoConfigURLString'] ?? 'unknown'}) '
            '— PAC scripts are not evaluated; using direct/env proxy',
      );
    }
    return null;
  }

  static String? _proxyString(
    String? host,
    String? port, {
    String scheme = 'PROXY',
  }) {
    if (host == null || host.isEmpty) return null;
    final p = port?.trim() ?? '';
    return p.isEmpty ? '$scheme $host' : '$scheme $host:$p';
  }

  static bool _flag(String? value) =>
      value == '1' || value?.toLowerCase() == 'true' || value == 'yes';

  /// Parses `scutil --proxy` dictionary output into key/value pairs.
  static Map<String, String> parseScutilProxy(String output) {
    final result = <String, String>{};
    for (final line in output.split('\n')) {
      final m = RegExp(r'^\s*([A-Za-z0-9_]+)\s*:\s*(.*?)\s*$').firstMatch(line);
      if (m == null) continue;
      var value = m.group(2) ?? '';
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      result[m.group(1)!] = value;
    }
    return result;
  }

  static Map<String, String>? _cachedMacProxies;
  static DateTime? _cachedAt;

  /// Parses `scutil --proxy`, the same SystemConfiguration dictionary macOS
  /// apps use for network proxy settings (including VPN-provided proxies).
  static Map<String, String> _readMacProxySettings() {
    final now = DateTime.now();
    final cached = _cachedMacProxies;
    final at = _cachedAt;
    if (cached != null && at != null && now.difference(at).inSeconds < 30) {
      return cached;
    }
    final result = <String, String>{};
    try {
      final res = io.Process.runSync(
        '/usr/sbin/scutil',
        const ['--proxy'],
      );
      if (res.exitCode == 0) {
        result.addAll(parseScutilProxy(res.stdout as String));
      }
    } catch (e) {
      DebugLog.log('TT-HTTP', 'scutil --proxy failed: $e');
    }
    _cachedMacProxies = result;
    _cachedAt = now;
    DebugLog.log(
      'TT-HTTP',
      'system proxies: HTTP=${_flag(result['HTTPEnable'])} '
          'HTTPS=${_flag(result['HTTPSEnable'])} '
          'SOCKS=${_flag(result['SOCKSEnable'])} '
          'PAC=${_flag(result['ProxyAutoConfigEnable'])}',
    );
    return result;
  }
}
