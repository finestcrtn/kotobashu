// macOS HTTP client backed by URLSession (registered in MainFlutterWindow.swift)
// so external TextTutor requests use the system's proxy/VPN/PAC configuration.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Uses Foundation's URLSession on macOS; every other platform falls back to
/// [http.IOClient] with the caller's proxy configuration.
class SystemHttpClient extends http.BaseClient {
  SystemHttpClient() : _channel = const MethodChannel('com.kotoba.kotoba/system_http');

  final MethodChannel _channel;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bodyBytes = await request.finalize().toBytes();
    final reply = await _channel.invokeMapMethod<String, dynamic>('request', {
      'method': request.method,
      'url': request.url.toString(),
      'headers': request.headers,
      'body': (request.method == 'GET' || request.method == 'HEAD')
          ? null
          : utf8.decode(bodyBytes, allowMalformed: true),
    });
    if (reply == null) {
      throw http.ClientException('URLSession returned no response');
    }
    final raw = reply['body'] as String?;
    final bytes = raw == null ? Uint8List(0) : base64.decode(raw);
    final headers = (reply['headers'] as Map?)?.map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        ) ??
        <String, String>{};
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      (reply['statusCode'] as num?)?.toInt() ?? 0,
      headers: headers,
      request: request,
    );
  }
}
