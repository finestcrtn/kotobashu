// Online TTS through Microsoft's Edge/Bing neural speech endpoint.
//
// The app already splits every reply into single-language chunks and labels each
// one (TtsSegmenter + TtsLanguageLabeler). That is exactly what this provider
// needs: Edge cannot detect languages and its SSML accepts only ONE <voice> per
// request, so [SpeechService] sends one request per run of same-language chunks
// with a voice chosen from [kEdgeVoices]. No accent guessing, no second labeler.
//
// Protocol notes (verified against the live service):
//   * The handshake needs Sec-MS-GEC, generated in edge_tts_drm.dart, plus a
//     fixed public token and an Edge User-Agent. A plain WebSocket.connect()
//     is rejected with 403 because dart:io sends a Host header with port 0;
//     building the upgrade by hand with an explicit Host succeeds.
//   * Binary frames start with a two-byte big-endian header length. The audio
//     payload begins at headerLength + 2 and is 48 kbps CBR MP3, so its
//     duration is bytes / 6000 seconds.
//   * The service ends a request with a text frame whose headers include
//     `Path:turn.end`.
//   * X-RequestId and ConnectionId must be 32 hex chars, NOT a dashed UUID.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../debug/debug_log.dart';
import 'edge_tts_drm.dart';

/// One neural voice per supported language code. The 31 codes are the app's
/// TTS/STT/LLM intersection (LanguagePair.supportedLanguages); voices are the
/// standard Edge names shipped by the public voice list.
const Map<String, String> kEdgeVoices = {
  'ar': 'ar-SA-ZariyahNeural',
  'bg': 'bg-BG-KalinaNeural',
  'cs': 'cs-CZ-VlastaNeural',
  'da': 'da-DK-ChristelNeural',
  'de': 'de-DE-KatjaNeural',
  'el': 'el-GR-AthinaNeural',
  'en': 'en-US-GuyNeural',
  'es': 'es-ES-ElviraNeural',
  'et': 'et-EE-AnuNeural',
  'fi': 'fi-FI-NooraNeural',
  'fr': 'fr-FR-DeniseNeural',
  'hi': 'hi-IN-SwaraNeural',
  'hr': 'hr-HR-MarijaNeural',
  'hu': 'hu-HU-NoemiNeural',
  'id': 'id-ID-GadisNeural',
  'it': 'it-IT-ElsaNeural',
  'ja': 'ja-JP-NanamiNeural',
  'ko': 'ko-KR-SunHiNeural',
  'lt': 'lt-LT-OnaNeural',
  'lv': 'lv-LV-EveritaNeural',
  'nl': 'nl-NL-ColetteNeural',
  'pl': 'pl-PL-ZofiaNeural',
  'pt': 'pt-BR-FranciscaNeural',
  'ro': 'ro-RO-AlinaNeural',
  'ru': 'ru-RU-SvetlanaNeural',
  'sk': 'sk-SK-ViktoriaNeural',
  'sl': 'sl-SI-PetraNeural',
  'sv': 'sv-SE-HilleviNeural',
  'tr': 'tr-TR-EmelNeural',
  'uk': 'uk-UA-PolinaNeural',
  'vi': 'vi-VN-HoaiMyNeural',
};

/// Fallback for an unknown code. This voice speaks several languages with the
/// right accent, so a code outside the map is still speakable.
const String kEdgeFallbackVoice = 'en-US-EmmaMultilingualNeural';

/// Edge voice for [lang]. Unknown codes use the multilingual fallback rather
/// than failing the request.
String edgeVoiceFor(String lang) =>
    kEdgeVoices[lang.toLowerCase()] ?? kEdgeFallbackVoice;

/// Converts the app's 0.6–2.0 speed into an SSML `prosody rate`.
///
/// Clamped to Edge's comfortable range so an extreme setting cannot produce
/// an unusable request. 1.0 is natural (no change).
String edgeRateForSpeed(double speed) {
  final pct = (((speed - 1.0) * 100).round()).clamp(-50, 100);
  return pct >= 0 ? '+$pct%' : '$pct%';
}

/// Escapes text for embedding in SSML and drops the control characters the
/// service rejects (notably vertical tab, common in OCR text).
String escapeForSsml(String text) {
  final sb = StringBuffer();
  for (final rune in text.runes) {
    if ((rune >= 0 && rune <= 8) ||
        rune == 11 ||
        rune == 12 ||
        (rune >= 14 && rune <= 31)) {
      sb.write(' ');
      continue;
    }
    switch (rune) {
      case 0x26: // &
        sb.write('&amp;');
      case 0x3C: // <
        sb.write('&lt;');
      case 0x3E: // >
        sb.write('&gt;');
      case 0x22: // "
        sb.write('&quot;');
      case 0x27: // '
        sb.write('&apos;');
      default:
        sb.writeCharCode(rune);
    }
  }
  return sb.toString();
}

/// Builds the one-voice script Edge accepts.
String buildEdgeSsml(String text, String voice, String rate) =>
    "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' "
    "xml:lang='en-US'>"
    "<voice name='$voice'>"
    "<prosody pitch='+0Hz' rate='$rate' volume='+0%'>$text</prosody>"
    "</voice></speak>";

/// Result of one Edge synthesis: CBR MP3 bytes and their approximate duration.
class EdgeTtsAudio {
  const EdgeTtsAudio(this.mp3, this.durationMs, this.voice);

  final Uint8List mp3;
  final int durationMs;
  final String voice;
}

/// Thrown when the service cannot be reached or refuses a request.
class EdgeTtsException implements Exception {
  const EdgeTtsException(this.message);
  final String message;
  @override
  String toString() => 'EdgeTtsException: $message';
}

const Duration _kEdgeTimeout = Duration(seconds: 30);
const int _kMaxTextBytes = 3600;

final Random _random = Random.secure();

String _hexId() {
  final sb = StringBuffer();
  for (var i = 0; i < 32; i++) {
    sb.write(_random.nextInt(16).toRadixString(16));
  }
  return sb.toString();
}

const List<String> _weekdays = [
  'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun',
];
const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// The JavaScript-style date Edge expects in X-Timestamp. Always UTC.
String _twoDigits(int v) => v.toString().padLeft(2, '0');

String edgeTimestamp([DateTime? now]) {
  final d = (now ?? DateTime.now()).toUtc();
  final two = _twoDigits;
  return '${_weekdays[d.weekday - 1]} ${_months[d.month - 1]} ${two(d.day)} '
      '${d.year} ${two(d.hour)}:${two(d.minute)}:${two(d.second)} '
      'GMT+0000 (Coordinated Universal Time)';
}

class EdgeTtsClient {
  EdgeTtsClient({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;
  double _clockSkewSeconds = 0;
  bool _closed = false;

  /// Synthesizes [text] with one voice. [lang] selects the voice; [speed]
  /// becomes an SSML rate. Long text is split into separate requests and their
  /// MP3 byte streams are concatenated (MP3 frames are self-synchronising).
  Future<EdgeTtsAudio> synthesize(
    String text, {
    required String lang,
    double speed = 1.0,
  }) async {
    if (text.trim().isEmpty) {
      return EdgeTtsAudio(Uint8List(0), 0, edgeVoiceFor(lang));
    }
    final voice = edgeVoiceFor(lang);
    final rate = edgeRateForSpeed(speed);
    final escaped = escapeForSsml(text.trim());
    final parts = _splitByBytes(escaped, _kMaxTextBytes);
    final audio = BytesBuilder(copy: false);
    for (final part in parts) {
      audio.add(await _synthesizePart(part, voice, rate));
    }
    final mp3 = audio.takeBytes();
    // 48 kbps mono CBR: 6000 bytes per second, one 48 ms frame = 288 bytes.
    final durationMs = (mp3.length / 6).round();
    DebugLog.log('TTS-EDGE',
        'lang=$lang voice=$voice rate=$rate bytes=${mp3.length} (~${durationMs}ms)');
    return EdgeTtsAudio(mp3, durationMs, voice);
  }

  Future<Uint8List> _synthesizePart(String escapedText, String voice, String rate) async {
    // Retry once after correcting clock skew. Microsoft returns 403 with a
    // Date header when this machine's clock is more than a few seconds off;
    // edge-tts does the same correction.
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = generateEdgeGecToken(clockSkewSeconds: _clockSkewSeconds);
      final requestId = _hexId();
      final uri = Uri.https('speech.platform.bing.com',
          '/consumer/speech/synthesize/readaloud/edge/v1', {
        'TrustedClientToken': kEdgeTrustedClientToken,
        'Sec-MS-GEC': token,
        'Sec-MS-GEC-Version': kEdgeGecVersion,
        'ConnectionId': _hexId(),
      });
      try {
        return await _openAndSpeak(uri, requestId, escapedText, voice, rate);
      } on EdgeTtsException catch (e) {
        if (!e.toString().contains('403') || attempt == 1) rethrow;
        final skew = await _serverClockSkew();
        if (skew == null) rethrow;
        _clockSkewSeconds = skew;
        DebugLog.log('TTS-EDGE',
            'clock skew corrected by ${skew.toStringAsFixed(1)}s; retrying');
      }
    }
    throw const EdgeTtsException('unreachable');
  }

  Future<Uint8List> _openAndSpeak(
    Uri uri,
    String requestId,
    String escapedText,
    String voice,
    String rate,
  ) async {
    final req = await _client.getUrl(uri);
    req.headers
      ..set('Host', 'speech.platform.bing.com')
      ..set('Connection', 'Upgrade')
      ..set('Upgrade', 'websocket')
      ..set('Sec-WebSocket-Key', base64.encode(_randomBytes(16)))
      ..set('Sec-WebSocket-Version', '13')
      ..set('Origin', 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold')
      ..set('User-Agent',
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0')
      ..set('Accept-Language', 'en-US,en;q=0.9')
      ..set('Cookie', 'muid=${_hexId()}${_hexId()};');

    final response = await req.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 101) {
      await response.drain<void>();
      throw EdgeTtsException('handshake HTTP ${response.statusCode}');
    }
    final socket = await response.detachSocket();
    WebSocket? ws;
    StreamSubscription<dynamic>? sub;
    final audio = BytesBuilder(copy: false);
    final done = Completer<Uint8List>();
    void finish([Object? error]) {
      sub?.cancel();
      // ignore: unawaited_futures
      ws?.close();
      if (done.isCompleted) return;
      if (error != null) {
        done.completeError(error is EdgeTtsException
            ? error
            : EdgeTtsException('$error'));
      } else {
        done.complete(audio.takeBytes());
      }
    }

    try {
      ws = WebSocket.fromUpgradedSocket(socket, serverSide: false);
      sub = ws.listen((message) {
        if (message is String) {
          final parsed = parseEdgeTextMessage(message);
          if (parsed?['Path'] == 'turn.end') finish();
          return;
        }
        if (message is List<int>) {
          final payload = parseEdgeAudioFrame(message);
          if (payload != null && payload.isNotEmpty) audio.add(payload);
        }
      }, onError: finish, onDone: () {
        if (!done.isCompleted) {
          finish(const EdgeTtsException('connection closed before turn.end'));
        }
      });

      final stamp = edgeTimestamp();
      ws.add('X-Timestamp:$stamp\r\n'
          'Content-Type:application/json; charset=utf-8\r\n'
          'Path:speech.config\r\n\r\n'
          '{"context":{"synthesis":{"audio":{"metadataoptions":{'
          '"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"'
          '},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}\r\n');
      ws.add('X-RequestId:$requestId\r\n'
          'Content-Type:application/ssml+xml\r\n'
          'X-Timestamp:${stamp}Z\r\n'
          'Path:ssml\r\n\r\n'
          '${buildEdgeSsml(escapedText, voice, rate)}');
    } catch (e) {
      finish(e);
    }

    try {
      final bytes = await done.future.timeout(_kEdgeTimeout);
      if (bytes.isEmpty) {
        throw const EdgeTtsException('service returned no audio');
      }
      return bytes;
    } on TimeoutException {
      finish(const EdgeTtsException('timed out waiting for audio'));
      rethrow;
    }
  }

  /// Reads the server Date header to correct a wrong local clock.
  Future<double?> _serverClockSkew() async {
    try {
      final req = await _client.getUrl(Uri.https(
        'speech.platform.bing.com',
        '/consumer/speech/synthesize/readaloud/voices/list',
        {'trustedclienttoken': kEdgeTrustedClientToken},
      ));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final raw = res.headers.value('date');
      await res.drain<void>();
      if (raw == null) return null;
      final server = HttpDate.parse(raw).toUtc();
      return server.difference(DateTime.now().toUtc()).inMilliseconds / 1000.0;
    } catch (_) {
      return null;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close();
  }
}

List<int> _randomBytes(int count) =>
    List<int>.generate(count, (_) => _random.nextInt(256));

/// Parses a text frame's headers. Returns null when the frame is malformed.
/// Public so the wire format can be tested without touching the network.
Map<String, String>? parseEdgeTextMessage(String raw) {
  final bytes = utf8.encode(raw);
  final sep = _indexOf(bytes, _crlfcrlf);
  if (sep < 0) return null;
  final headers = <String, String>{};
  for (final line in utf8
      .decode(bytes.sublist(0, sep))
      .split('\r\n')) {
    final i = line.indexOf(':');
    if (i > 0) headers[line.substring(0, i).trim()] = line.substring(i + 1).trim();
  }
  return headers;
}

const List<int> _crlfcrlf = [13, 10, 13, 10];

int _indexOf(List<int> haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var ok = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

/// Extracts the MP3 payload from a binary frame, or null when it is not audio.
/// Public so the two-byte length prefix can be tested without a live socket.
Uint8List? parseEdgeAudioFrame(List<int> bytes) {
  if (bytes.length < 2) return null;
  final headerLen = (bytes[0] << 8) | bytes[1];
  final payloadStart = headerLen + 2;
  if (payloadStart > bytes.length) return null;
  final header = utf8.decode(bytes.sublist(2, payloadStart), allowMalformed: true);
  if (!header.contains('Path:audio')) return null;
  return Uint8List.fromList(bytes.sublist(payloadStart));
}

/// Splits escaped text into UTF-8-safe pieces under [limit] bytes, preferring
/// whitespace boundaries. Each piece gets its own voice request.
List<String> _splitByBytes(String text, int limit) {
  final out = <String>[];
  var rest = text;
  if (utf8.encode(rest).length <= limit) {
    return [rest];
  }
  while (rest.isNotEmpty) {
    if (utf8.encode(rest).length <= limit) {
      out.add(rest);
      break;
    }
    var end = limit < rest.length ? limit : rest.length;
    while (end > 1 && utf8.encode(rest.substring(0, end)).length > limit) {
      end--;
    }
    var cut = rest.lastIndexOf(' ', end);
    if (cut < end ~/ 2) cut = end;
    final piece = rest.substring(0, cut).trim();
    if (piece.isNotEmpty) out.add(piece);
    rest = rest.substring(cut).trimLeft();
  }
  return out;
}

