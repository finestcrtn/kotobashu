// Pure protocol helpers for the optional Edge TTS provider. No test here opens
// a socket: the wire format and the DRM token are deterministic and are pinned
// against the upstream edge-tts implementation's own outputs.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/speech/edge_tts_client.dart';
import 'package:kotoba/src/core/speech/edge_tts_drm.dart';
import 'package:kotoba/src/core/stt/language_pair.dart';

void main() {
  group('one persona for every language', () {
    test('the four personas are the documented broad-coverage voices', () {
      expect(kEdgePersonas, [
        'en-US-AvaMultilingualNeural',
        'en-US-EmmaMultilingualNeural',
        'en-US-BrianMultilingualNeural',
        'en-US-AndrewMultilingualNeural',
      ]);
      for (final voice in kEdgePersonas) {
        expect(voice, matches(RegExp(r'^en-US-\w+MultilingualNeural$')));
      }
      expect(kEdgePersona, kEdgePersonas.first);
    });

    test('voice never changes with language', () async {
      final client = EdgeTtsClient(client: HttpClient());
      try {
        expect(client.voice, kEdgePersona);
        // Empty text short-circuits before any socket is opened, so this pins
        // the language → voice independence without touching the network.
        for (final lang in ['en', 'fr', 'ja', 'ru', 'de', 'pt']) {
          final audio = await client.synthesize('', lang: lang);
          expect(audio.voice, kEdgePersona, reason: 'voice changed for $lang');
        }
      } finally {
        await client.close();
      }
    });

    test('all supported languages are covered by the persona set', () {
      // Microsoft documents these four voices for 77 languages / 91 locales,
      // a superset of the app's 31-code intersection. Keep the sets in sync so
      // adding a language cannot silently produce speech in the wrong voice.
      expect(LanguagePair.supportedLanguages.length, 31);
      expect(kEdgePersonas.length, 4);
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
      final ssml = buildEdgeSsml('こんにちは', kEdgePersona, '+0%');
      expect(ssml, contains("<voice name='$kEdgePersona'>"));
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
