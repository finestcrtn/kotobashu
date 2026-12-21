// Web-page import: reader-mode extraction must yield article prose, not page
// chrome. Fixtures are saved HTML snapshots, so tests never need the network.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/text_tutor/text_tutor_web_import.dart';

Matcher failsWith(TextTutorWebImportFailure kind) => throwsA(
  isA<TextTutorWebImportException>().having((e) => e.kind, 'kind', kind),
);

const String noisyPage = '''
<!DOCTYPE html>
<html><head><title>Journal</title>
<script>var x = 1;</script><style>.nav { color: red }</style></head>
<body>
  <nav>ホーム メニュー ログイン 検索 おすすめ</nav>
  <aside class="sidebar">関連記事: 記事A 記事B</aside>
  <header> quotidiano — news </header>
  <article>
    <h1>今日の天気</h1>
    <p>今日は<ruby>晴天<rt>せいてん</rt></ruby>です。<span>空がとてもきれいでした。</span></p>
    <p>明日も晴れるでしょう。風は強くないと思います。</p>
    <p>週末には雲が多くなるかもしれません。それでも気温は高めで、過ごしやすい一日になりそうです。</p>
    <p>この季節には朝晩の冷え込みが少しずつ和らぎます。外出するときは薄手の服で十分でしょう。</p>
    <div class="share">この記事をシェア</div>
  </article>
  <footer>Copyright 2026 All rights reserved</footer>
</body></html>
''';

void main() {
  test('URL parsing accepts bare hosts and refuses non-http schemes', () {
    expect(
      TextTutorWebImport.parseUrl('example.com/a').toString(),
      'https://example.com/a',
    );
    expect(
      TextTutorWebImport.parseUrl('http://localhost:8080/x').scheme,
      'http',
    );
    expect(
      () => TextTutorWebImport.parseUrl('javascript:alert(1)'),
      failsWith(TextTutorWebImportFailure.badUrl),
    );
    expect(
      () => TextTutorWebImport.parseUrl('   '),
      failsWith(TextTutorWebImportFailure.badUrl),
    );
  });

  test(
    'reader mode keeps the article and drops nav, ads, chrome and furigana',
    () {
      final result = TextTutorWebImport.fromHtml(
        noisyPage,
        Uri.parse('https://example.org/weather'),
        targetLanguage: 'ja',
      );
      expect(result.url, 'https://example.org/weather');
      expect(result.title, 'Journal');
      expect(result.text, contains('今日の天気'));
      expect(result.text, contains('今日は晴天です。'));
      expect(result.text, contains('空がとてもきれいでした。'));
      expect(result.text, contains('明日も晴れるでしょう。'));

      for (final noise in [
        'ホーム',
        'ログイン',
        '関連記事',
        'この記事をシェア',
        'Copyright',
        '<script',
        '<rt>',
        'せいてん',
      ]) {
        expect(result.text, isNot(contains(noise)), reason: '$noise leaked');
      }
    },
  );

  test('Mozilla Japanese fixture returns clean story prose', () {
    final result = TextTutorWebImport.fromHtml(
      File('test/fixtures/web_import/mozilla-hukumusume.html')
          .readAsStringSync(),
      Uri.parse('https://example.org/hukumusume'),
      targetLanguage: 'ja',
    );
    expect(result.text, contains('肉をくわえたイヌ'));
    expect(result.text, contains('欲張るとけっきょく損をする'));
    expect(result.text, isNot(contains('<')));
    expect(result.text, isNot(contains('script')));
    // Breadcrumb trail is page chrome, not story text.
    expect(result.text, isNot(contains('福娘童話集 >')));
  });

  test('Japanese Wikipedia snapshot returns article prose, not UI text', () {
    final result = TextTutorWebImport.fromHtml(
      File('test/fixtures/web_import/ja-wikipedia-gengogaku.html')
          .readAsStringSync(),
      Uri.parse('https://ja.wikipedia.org/wiki/%E8%A8%80%E8%AA%9E%E5%AD%A6'),
      targetLanguage: 'ja',
    );
    expect(result.text, contains('言語学（げんごがく'));
    expect(result.text, contains('音声学'));
    expect(result.text.length, greaterThan(1000));
    expect(result.text, isNot(contains('<')));
    expect(result.text, isNot(contains('&lt;')));
    expect(result.text, isNot(contains('出典:')));
    for (final chrome in ['メニュー', 'ログイン', '検索', 'ヘルプ', 'サイドバー']) {
      expect(result.text, isNot(contains(chrome)), reason: '$chrome leaked');
    }
  });

  test('watanoc Japanese blog post extracts clean paragraphs', () {
    final result = TextTutorWebImport.fromHtml(
      File('test/fixtures/web_import/watanoc.html').readAsStringSync(),
      Uri.parse('https://watanoc.com/post-1608-nishichiba'),
      targetLanguage: 'ja',
    );
    expect(result.text, contains('西千葉'));
    expect(result.text, contains('かき氷'));
    expect(result.text, contains('まっ茶'));
    expect(result.text.split('\n').length, greaterThan(5));
    expect(result.text, isNot(contains('<')));
    expect(result.text, isNot(contains('&lt;')));
  });

  test('Genius lyrics page extracts the Japanese lyrics cleanly', () {
    final result = TextTutorWebImport.fromHtml(
      File('test/fixtures/web_import/genius.html').readAsStringSync(),
      Uri.parse('https://genius.com/Ado-freedom-lyrics'),
      targetLanguage: 'ja',
    );
    expect(result.text, contains('Ado「FREEDOM」歌詞'));
    expect(result.text, contains('コソコソして隠したがったって'));
    expect(result.text, contains('同情じゃ救えないから'));
    expect(result.text, isNot(contains('<')));
    expect(result.text, isNot(contains('&lt;')));
  });

  test('Shift_JIS hukumusume page decodes and extracts the story', () async {
    final bytes = File('test/fixtures/web_import/hukumusume-shiftjis.html')
        .readAsBytesSync();
    // Serve the raw Shift_JIS bytes without a header charset; the page's meta
    // charset must drive decoding (same path as live fetch).
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..headers.contentType = ContentType('text', 'html')
        ..add(bytes)
        ..close();
    });
    final result = await TextTutorWebImport.fetch(
      Uri.parse('http://${server.address.host}:${server.port}/a'),
      targetLanguage: 'ja',
    );
    expect(result.text, contains('きんぴか の やかん'));
    expect(result.text, contains('raccoon dog'));
    expect(result.text, contains('むかしむかし'));
    expect(result.text, isNot(contains('<')));
    expect(result.text, isNot(contains('\ufffd')));
  });

  test('Satori Reader embedded article model extracts real prose', () {
    final result = TextTutorWebImport.fromHtml(
      File('test/fixtures/web_import/satori.html').readAsStringSync(),
      Uri.parse(
        'https://www.satorireader.com/articles/hina-matsuri-episode-1-edition-m',
      ),
      targetLanguage: 'ja',
    );
    expect(result.text, contains('今日は３月３日、ひな祭りだ。'));
    expect(result.text, contains('おひな様は、早めに飾るの。'));
    expect(result.text, contains('祖母からのラインだった。'));
    expect(result.text, isNot(contains('Display Settings')));
    expect(result.text, isNot(contains('Create a free account')));
    expect(result.text, isNot(contains('<')));
  });

  test('empty JS shell produces a clear no-content failure', () {
    expect(
      () => TextTutorWebImport.fromHtml(
        '<html><body><div id="root"></div>'
        '<script>document.write("loading")</script></body></html>',
        Uri.parse('https://example.org/app'),
      ),
      failsWith(TextTutorWebImportFailure.noContent),
    );
  });

  test('cleanup decodes entities and strips tag remnants', () {
    expect(
      TextTutorWebImport.cleanup(
        '<p> 今日は &nbsp;いい天気 &amp; 暖かい。 </p>\n'
        '&lt;span&gt;  <b>残り</b>  \n関連記事を見る',
        targetLanguage: 'ja',
      ),
      '今日は いい天気 & 暖かい。\n残り',
    );
  });

  test('post-JS rendered DOM uses the same clean article extraction', () {
    // This is what the WebView hands back on Android/Windows/macOS: the same
    // page after JS ran, including UI chrome. It must go through the same
    // Dart extractor as the Linux fetch path.
    const rendered = '''
<html><body>
  <div>Display Settings</div>
  <nav>ログイン 検索 メニュー</nav>
  <article>
    <h1>ひな祭り、第一話</h1>
    <p>今日は３月３日、ひな祭りだ。</p>
    <p>「おひな様は、早めに飾るの。そして、ひな祭りが終わったらすぐに片づけるのよ。そうしないと、お嫁に行くのが遅くなるの」</p>
    <p>子供の頃、母にそう聞かされていた。おひな様はすぐに片づけたのに、私はまだ結婚していない。</p>
    <p>３５歳、一人暮らしの会社員。３年付き合った彼と、別れたばかりの独身だ。</p>
  </article>
  <div>Load Discussion</div>
</body></html>
''';
    final result = TextTutorWebImport.fromHtml(
      rendered,
      Uri.parse(
        'https://www.satorireader.com/articles/hina-matsuri-episode-1-edition-m',
      ),
      targetLanguage: 'ja',
    );
    expect(result.text, contains('今日は３月３日、ひな祭りだ。'));
    expect(result.text, contains('おひな様は、早めに飾るの。'));
    expect(result.text, contains('私はまだ結婚していない。'));
    expect(result.text, isNot(contains('Display Settings')));
    expect(result.text, isNot(contains('Load Discussion')));
    expect(result.text, isNot(contains('ログイン')));
    expect(
      () => TextTutorWebImport.fromHtml(
        '<html><body><div id="app"></div></body></html>',
        Uri.parse('https://example.org/a'),
      ),
      failsWith(TextTutorWebImportFailure.noContent),
    );
  });

  test('works for other language pairs (German) without Japanese rules', () {
    const german = '''
<!DOCTYPE html>
<html><head><title>Nachrichten</title><script>var x=1;</script></head>
<body>
  <nav>Startseite Menü Anmelden Suche</nav>
  <article>
    <h1>Das Wetter heute</h1>
    <p>Heute ist es sonnig und warm. Der Himmel ist fast wolkenlos und ein leichter Wind weht durch die Stadt.</p>
    <p>Morgen soll es ebenfalls freundlich bleiben. Viele Menschen werden wohl einen Spaziergang im Park machen.</p>
    <p>Am Wochenende kühlt es am Abend etwas ab, tagsüber bleibt es aber angenehm mild.</p>
  </article>
  <footer>Cookie Einstellungen</footer>
</body></html>
''';
    final result = TextTutorWebImport.fromHtml(
      german,
      Uri.parse('https://example.de/wetter'),
      targetLanguage: 'de',
    );
    expect(result.text, contains('Heute ist es sonnig und warm.'));
    expect(result.text, contains('Spaziergang im Park'));
    expect(result.text, isNot(contains('Startseite')));
    expect(result.text, isNot(contains('Cookie')));
    expect(result.text, isNot(contains('<')));
  });

  test('Japanese-only cleanup rules are gated by target language', () {
    // A Japanese chrome line is dropped for Japanese, kept for other targets.
    const raw = '関連記事を見る\nNützlicher Text';
    expect(
      TextTutorWebImport.cleanup(raw, targetLanguage: 'ja'),
      'Nützlicher Text',
    );
    expect(
      TextTutorWebImport.cleanup(raw, targetLanguage: 'de'),
      contains('関連記事を見る'),
    );
    // Furigana readings are stripped only for Japanese.
    const html =
        '<html><body><article>'
        '<p>今日は<ruby>晴天<rt>せいてん</rt></ruby>です。'
        'とても気持ちのよい一日になりました。明日も晴れるでしょう。</p>'
        '<p>朝から青い空が広がっていて、公園を散歩する人たちの姿も多く見られました。'
        '午後は少し風が出るかもしれませんが、過ごしやすい天気が続くようです。'
        '週末にかけても同じような天気が続き、多くの人が外出を楽しめそうです。'
        '夜は少し冷えるので、薄い上着を持っていくと安心でしょう。</p>'
        '</article></body></html>';
    final ja = TextTutorWebImport.fromHtml(
      html,
      Uri.parse('https://example.org/a'),
      targetLanguage: 'ja',
    );
    expect(ja.text, isNot(contains('せいてん')));
    final de = TextTutorWebImport.fromHtml(
      html,
      Uri.parse('https://example.org/a'),
      targetLanguage: 'de',
    );
    expect(de.text, contains('せいてん'));
  });

  test('fetch decodes a Japanese page from a local server', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await server.close(force: true);
    });
    server.listen((request) {
      request.response
        ..headers.contentType = ContentType('text', 'html', charset: 'utf-8')
        ..write(
          '<html><body><article><p>${'日本語の本文です。' * 20}</p>'
          '</article></body></html>',
        )
        ..close();
    });
    final uri = Uri.parse('http://${server.address.host}:${server.port}/a');
    final result = await TextTutorWebImport.fetch(uri);
    expect(result.text, contains('日本語の本文です。'));
    expect(result.text, isNot(contains('<')));
  });
}
