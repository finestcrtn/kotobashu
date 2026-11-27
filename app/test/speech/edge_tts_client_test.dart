// Pure protocol helpers for the optional Edge TTS provider. No test here opens
// a socket: the wire format and the DRM token are deterministic and are pinned
// against the upstream edge-tts implementation's own outputs.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/edge_tts_client.dart';
import 'package:kotoba/src/core/speech/edge_tts_drm.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  group('language → voice mapping', () {
    test('every supported language has a native voice', () {
      for (final code in LanguagePair.supportedLanguages) {
        expect(kEdgeVoices[code], isNotNull, reason: 'no Edge voice for $code');
        expect(kEdgeVoices[code], matches(RegExp(r'^[a-z]{2}-[A-Z]{2}-\w+Neural$')),
            reason: 'bad voice name for $code');
      }
      expect(kEdgeVoices.length, LanguagePair.supportedLanguages.length);
    });

    test('unknown codes fall back instead of failing the request', () {
      expect(edgeVoiceFor('zh'), kEdgeFallbackVoice);
      expect(edgeVoiceFor('JA'), 'ja-JP-NanamiNeural');
    });
  });

  group('speed and SSML', () {
    test('rate maps 1.0 to natural and clamps extremes', () {
      expect(edgeRateForSpeed(1.0), '+0%');
      expect(edgeRateForSpeed(1.2), '+20%');
      expect(edgeRateForSpeed(0.8), '-20%');
      expect(edgeRateForSpeed(9), '+100%');
      expect(edgeRateForSpeed(0.1), '-50%');
    });

    test('text is XML-escaped and control characters become spaces', () {
      final escaped = escapeForSsml("a & b <c> \"d\" 'e'\u000Bf");
      expect(escaped, "a &amp; b &lt;c&gt; &quot;d&quot; &apos;e&apos; f");
    });

    test('SSML has exactly one voice, as Edge requires', () {
      final ssml = buildEdgeSsml('こんにちは', 'ja-JP-NanamiNeural', '+0%');
      expect(ssml, contains("<voice name='ja-JP-NanamiNeural'>"));
      expect(ssml, contains("rate='+0%'"));
      expect(ssml.split('<voice').length - 1, 1);
      expect(ssml, contains('こんにちは'));
    });
  });

  group('wire frames', () {
    test('a turn.end text frame is recognised', () {
      const raw = 'X-RequestId:abc\r\n'
          'Content-Type:application/json; charset=utf-8\r\n'
          'Path:turn.end\r\n\r\n'
          '{}';
      final headers = parseEdgeTextMessage(raw);
      expect(headers, isNotNull);
      expect(headers!['Path'], 'turn.end');
    });

    test('an audio binary frame yields the MP3 payload after the header', () {
      final header = utf8.encode('Content-Type:audio/mpeg\r\nPath:audio\r\n');
      final payload = Uint8List.fromList([0xFF, 0xF3, 0x64, 0xC4]);
      final frame = <int>[
        (header.length >> 8) & 0xFF,
        header.length & 0xFF,
        ...header,
        ...payload,
      ];
      final audio = parseEdgeAudioFrame(frame);
      expect(audio, isNotNull);
      expect(audio, payload);
    });

    test('a frame with no audio path is ignored', () {
      final header = utf8.encode('Path:turn.end\r\n');
      final frame = <int>[0, header.length, ...header, 1, 2, 3];
      expect(parseEdgeAudioFrame(frame), isNull);
    });

    test('timestamps are UTC in the format Edge expects', () {
      final stamp = edgeTimestamp(DateTime.utc(2026, 11, 27, 4, 5, 6));
      expect(stamp, 'Fri Nov 27 2026 04:05:06 GMT+0000 '
          '(Coordinated Universal Time)');
    });
  });

  group('Sec-MS-GEC token', () {
    // Generated with edge-tts' own `drm.generate_sec_ms_gec_v2(t)` so a
    // regression in the BigInt port fails here instead of as a 403 at runtime.
    test('matches upstream for fixed timestamps', () {
      expect(
        generateEdgeGecToken(unixSeconds: 1774600000),
        '4A095CD43C4317A6-'
        '0E911146D47775C219BE4A4E3EF8AD7627DBB10E3683C49CB69B2777CFD058C4',
      );
      expect(
        generateEdgeGecToken(unixSeconds: 1774502400),
        '5E1076258F98D073-'
        'DC77EC0F4F7522DF288CCBD55C5D65659B414E5794FF708F947EACFA59F517AB',
      );
    });

    test('token has the v2 shape', () {
      expect(generateEdgeGecToken(), matches(RegExp(r'^[0-9A-F]{16}-[0-9A-F]{64}$')));
    });
  });
}
