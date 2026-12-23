import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_http_client.dart';

void main() {
  test('parses scutil --proxy dictionary', () {
    const output = '''
<dictionary> {
  HTTPEnable : 1
  HTTPProxy : "127.0.0.1"
  HTTPPort : 7890
  HTTPSEnable : 1
  HTTPSProxy : "127.0.0.1"
  HTTPSPort : 7890
  SOCKSEnable : 0
}
''';
    final map = TextTutorHttpClient.parseScutilProxy(output);
    expect(map['HTTPEnable'], '1');
    expect(map['HTTPProxy'], '127.0.0.1');
    expect(map['HTTPPort'], '7890');
    expect(map['HTTPSEnable'], '1');
    expect(map['SOCKSEnable'], '0');
  });

  test('loopback requests stay DIRECT', () {
    const proxy = {
      'HTTPEnable': '1',
      'HTTPProxy': '127.0.0.1',
      'HTTPPort': '7890',
    };
    expect(
      TextTutorHttpClient.proxyFor(Uri.parse('http://127.0.0.1:8080/health'),
          systemProxy: proxy),
      'DIRECT',
    );
    expect(
      TextTutorHttpClient.proxyFor(Uri.parse('http://localhost:8080/health'),
          systemProxy: proxy),
      'DIRECT',
    );
  });

  test('uses HTTPS proxy for HTTPS requests, HTTP and SOCKS fallbacks', () {
    const both = {
      'HTTPEnable': '1',
      'HTTPProxy': '127.0.0.1',
      'HTTPPort': '7890',
      'HTTPSEnable': '1',
      'HTTPSProxy': '127.0.0.1',
      'HTTPSPort': '7891',
    };
    expect(
      TextTutorHttpClient.proxyFor(Uri.parse('https://www.youtube.com'),
          systemProxy: both),
      'PROXY 127.0.0.1:7891',
    );
    expect(
      TextTutorHttpClient.proxyFor(Uri.parse('http://example.com'),
          systemProxy: both),
      'PROXY 127.0.0.1:7890',
    );

    const socks = {
      'SOCKSEnable': '1',
      'SOCKSProxy': '127.0.0.1',
      'SOCKSPort': '1080',
    };
    expect(
      TextTutorHttpClient.proxyFor(Uri.parse('https://www.youtube.com'),
          systemProxy: socks),
      'SOCKS5 127.0.0.1:1080',
    );
  });
}
