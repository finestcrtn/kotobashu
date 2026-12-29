// A gzipped model artifact is downloaded as .gz, verified against the .gz
// SHA-256, streamed through gunzip to its decompressed name, checked against
// gunzipRawBytes, and the .gz is removed. A second call must not re-download.
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/models/model_downloader.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late HttpServer server;
  late List<int> gzBytes;
  late List<int> rawBytes;
  late ModelArtifact artifact;
  var hits = 0;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('kotoba_gunzip');
    rawBytes = List<int>.generate(200000, (i) => (i * 31 + 7) & 0xff);
    final encoder = GZipEncoder();
    gzBytes = encoder.encode(rawBytes);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      hits++;
      req.response
        ..statusCode = 200
        ..contentLength = gzBytes.length
        ..add(gzBytes);
      await req.response.close();
    });
    artifact = ModelArtifact(
      repo: 'test/tinyasr',
      commit: '0000000000000000000000000000000000000000',
      path: 'models/sample.tzf.gz',
      localName: 'sample.tzf',
      sizeBytes: gzBytes.length,
      sha256: sha256OfBytes(gzBytes),
      licence: 'Apache-2.0',
      gunzipRawBytes: rawBytes.length,
      urlOverride: 'http://127.0.0.1:${server.port}',
    );
  });

  tearDown(() async {
    await server.close(force: true);
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('downloads, verifies, unzips and removes the .gz', () async {
    final dl = ModelDownloader(destinationDir: tmp);
    final out = await dl.download(artifact);
    expect(out, p.join(tmp.path, 'sample.tzf'));
    expect(File(out).readAsBytesSync(), rawBytes);
    expect(File(p.join(tmp.path, 'sample.tzf.gz')).existsSync(), isFalse);
    expect(File(p.join(tmp.path, 'sample.tzf.gz.part')).existsSync(), isFalse);
    expect(dl.isPresentBySize(artifact), isTrue);
    expect(await dl.isVerified(artifact), isTrue);
    expect(hits, 1);

    // Second call uses the decompressed file and never touches the network.
    final again = await dl.download(artifact);
    expect(again, out);
    expect(hits, 1);
  });

  test('wrong gz hash fails before gunzip writes the target', () async {
    final bad = ModelArtifact(
      repo: artifact.repo,
      commit: artifact.commit,
      path: artifact.path,
      localName: artifact.localName,
      sizeBytes: artifact.sizeBytes,
      sha256: '0' * 64,
      licence: artifact.licence,
      gunzipRawBytes: artifact.gunzipRawBytes,
      urlOverride: artifact.urlOverride,
    );
    final dl = ModelDownloader(
      destinationDir: tmp,
      maxAttempts: 1,
      sleep: (_) async {},
      clientFactory: HttpClient.new,
    );
    await expectLater(
      dl.download(bad),
      throwsA(isA<DownloadException>().having(
          (e) => e.reason, 'reason', DownloadFailure.checksumMismatch)),
    );
    expect(File(p.join(tmp.path, 'sample.tzf')).existsSync(), isFalse);
  });

  test('finishes gunzip from an already-verified .gz without downloading',
      () async {
    final dl = ModelDownloader(destinationDir: tmp);
    final gz = File(p.join(tmp.path, 'sample.tzf.gz'));
    gz.writeAsBytesSync(gzBytes);
    hits = 0;
    final out = await dl.download(artifact);
    expect(File(out).readAsBytesSync(), rawBytes);
    expect(hits, 0);
    expect(gz.existsSync(), isFalse);
  });
}
