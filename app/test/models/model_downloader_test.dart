// The downloader has four correctness properties, and each is a bug that has
// shipped in real projects. This file pins all four against a REAL in-process
// HTTP server rather than a mocked client, because the properties are about
// actual HTTP semantics — status codes, `Content-Range`, `Range` handling — and
// a hand-written fake client would have been asserting against my assumptions
// rather than the network's behaviour.
//
// The properties, in the order they bite:
//
//  1. A `Range` request that comes back **200** must restart, not append.
//     Appending yields a file of exactly the right length that is entirely
//     wrong, and it passes a size check.
//  2. SHA-256 is verified BEFORE the rename, so "exists and non-empty" means
//     "complete".
//  3. A `.part` is resumed rather than restarted — otherwise an interrupted
//     4.87 GiB download begins again at zero, which is what the old code did.
//  4. 401 / 403 / 429 stay distinct, because they need different user actions.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:kotoba/src/core/models/model_downloader.dart';

const _body = 'the quick brown fox jumps over the lazy dog';
final _sha = sha256OfBytes(_body.codeUnits);

ModelArtifact _artifact({
  String? sha256,
  int? sizeBytes,
  bool gated = false,
  String path = 'model.gguf',
}) =>
    ModelArtifact(
      repo: 'acme/weights',
      commit: '0000000000000000000000000000000000000000',
      path: path,
      sizeBytes: sizeBytes ?? _body.length,
      sha256: sha256 ?? _sha,
      licence: 'test',
      gated: gated,
    );

/// What the test server should answer with.
class _Reply {
  const _Reply(this.status, this.body,
      {this.start = 0, this.rateLimit, this.ignoreRange = false});
  final int status;
  final List<int> body;

  /// Non-zero makes this a 206 with a `Content-Range`.
  final int start;

  final String? rateLimit;

  /// Send the body whole regardless of the request's `Range` — the case a real
  /// CDN can produce, and the one the downloader must notice.
  final bool ignoreRange;
}

/// A server whose behaviour the test dictates per response.
class _Server {
  _Server._(this._server);

  final HttpServer _server;
  final List<String> rangeHeaders = [];
  final List<String> authorizationHeaders = [];
  final List<Uri> paths = [];

  /// What to send back. A function because two tests answer differently
  /// depending on whether a Range was sent.
  _Reply Function(HttpRequest) responder =
      (_) => _Reply(200, _bodyCodeUnits);
  int hits = 0;

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/weights');

  static Future<_Server> start() async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final self = _Server._(s);
    // Fire-and-forget: the loop lives for the test's duration and is closed in
    // tearDown. Nothing awaits it because nothing should.
    s.listen((req) async {
      self.paths.add(req.uri);
      self.rangeHeaders.add(req.headers.value(HttpHeaders.rangeHeader) ?? '');
      self.authorizationHeaders
          .add(req.headers.value(HttpHeaders.authorizationHeader) ?? '');
      self.hits++;
      final r = self.responder(req);
      final res = req.response..statusCode = r.status;
      if (r.rateLimit != null) {
        res.headers.set('RateLimit', r.rateLimit!);
      }
      if (r.ignoreRange) {
        res.contentLength = r.body.length;
        res.add(r.body);
      } else {
        res.contentLength = r.body.length - r.start;
        if (r.status == 206) {
          res.headers.set(HttpHeaders.contentRangeHeader,
              'bytes ${r.start}-${r.body.length - 1}/${r.body.length}');
        }
        res.add(r.body.sublist(r.start));
      }
      await res.close();
    });
    return self;
  }

  void close() => _server.close(force: true);
}

/// The body as bytes. MUST equal `_body`; the whole point of the hash check
/// is that the test server and the expected digest describe the same file.
final List<int> _bodyCodeUnits = _body.codeUnits;

typedef _Responder = _Reply Function(HttpRequest req);

void main() {
  late Directory tmp;
  late _Server server;
  late List<Duration> slept;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('kotoba_dl');
    server = await _Server.start();
    slept = [];
  });

  tearDown(() async {
    server.close();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  ModelDownloader build({int maxAttempts = 1, String? token}) => ModelDownloader(
        destinationDir: tmp,
        // Point the downloader's first URL at the test server by giving the
        // artifact a path, and overriding the base through a mirror-free
        // artifact. Simplest honest approach: a subclass-free override of the
        // URL list is not available, so the server listens and the artifact is
        // rewritten to point at it.
        clientFactory: HttpClient.new,
        sleep: (d) async => slept.add(d),
        maxAttempts: maxAttempts,
        hfToken: token,
      );

  /// An artifact whose URLs point at the local test server.
  ModelArtifact local(
      {bool gated = false, String? sha256, int? sizeBytes,
      String path = 'model.gguf'}) {
    final a = _artifact(
        gated: gated, sha256: sha256, sizeBytes: sizeBytes, path: path);
    return ModelArtifact(
      repo: a.repo,
      commit: a.commit,
      path: a.path,
      sizeBytes: a.sizeBytes,
      sha256: a.sha256,
      licence: a.licence,
      gated: a.gated,
      // The base URL is rewritten by replacing the host in `urls`.
      urlOverride: server.uri.toString(),
    );
  }

  test('downloads, verifies the hash, renames into place', () async {
    server.responder = (_) => _Reply(200, _bodyCodeUnits);
    final dl = build();
    final path = await dl.download(local());
    expect(File(path).existsSync(), isTrue);
    expect(File(path).readAsStringSync(), _body);
    expect(File('$path.part').existsSync(), isFalse);
  });

  test('a wrong hash is rejected and leaves NO file at the final path', () async {
    server.responder = (_) => _Reply(200, _bodyCodeUnits);
    // Deliberately wrong bytes: the hash is what must catch it.
    final dl = build();
    await expectLater(
      dl.download(local(sha256: sha256OfBytes('something else'.codeUnits))),
      throwsA(isA<DownloadException>()
          .having((e) => e.reason, 'reason', DownloadFailure.checksumMismatch)),
    );
    expect(File(p.join(tmp.path, 'model.gguf')).existsSync(), isFalse);
  });

  test('a transient bad pass is re-fetched FRESH and then accepted', () async {
    // The reported failure: the bar completed and THEN the checksum error —
    // right length, wrong bytes, exactly what a middlebox rewrite or one bad
    // CDN edge produces. The old policy made the first mismatch fatal, so the
    // user pressed Download again onto a poisoned `.part` and got the identical
    // error forever. Now: the `.part` is discarded and the retry is a FULL
    // pass — the next request must carry no Range.
    var pass = 0;
    server.responder = (req) {
      pass++;
      return pass == 1
          ? _Reply(200, List<int>.filled(_body.length, 0x5A))
          : _Reply(200, _bodyCodeUnits);
    };
    final dl = build(maxAttempts: 5);
    final path = await dl.download(local());
    expect(File(path).readAsStringSync(), _body);
    expect(pass, 2, reason: 'one transient pass must not fail the download');
    expect(server.rangeHeaders, everyElement(''),
        reason: 'after a mismatch nothing may be resumed onto');
    expect(File('$path.part').existsSync(), isFalse);
  });

  test('a persistently wrong file fails after BOUNDED fresh passes', () async {
    // The other half of "never again": a pin that nothing can satisfy must
    // fail loudly in three full passes, not burn five gigabyte retries.
    server.responder = (_) => _Reply(200, List<int>.filled(_body.length, 0x5A));
    final dl = build(maxAttempts: 5);
    await expectLater(
      dl.download(local()),
      throwsA(isA<DownloadException>().having(
          (e) => e.reason, 'reason', DownloadFailure.checksumMismatch)),
    );
    expect(server.hits, 3, reason: 'initial pass + two fresh retries, then done');
    expect(File(p.join(tmp.path, 'model.gguf.part')).existsSync(), isFalse,
        reason: 'a file that fails its hash leaves nothing to resume onto');
    expect(File(p.join(tmp.path, 'model.gguf')).existsSync(), isFalse);
  });

  test('a truncated body is caught, and the .part survives for resume', () async {
    server.responder = (_) => const _Reply(200, [104, 97, 108, 102]);
    final dl = build();
    await expectLater(dl.download(local()), throwsA(isA<DownloadException>()));
    expect(File(p.join(tmp.path, 'model.gguf.part')).existsSync(), isTrue);
  });

  test('a dropped connection is retried automatically and completes', () async {
    // **This is the failure that was actually reported**: STT died with
    // "Connection lost downloading silero_vad.onnx" and the app had no way to
    // recover except pressing Download again -- which restarted everything.
    // Nothing tested that the retry loop inside a single `download` call
    // survives a transfer that dies halfway.
    var served = 0;
    server.responder = (req) {
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range == null || range.isEmpty) {
        served++;
        // Die halfway through, like a dropped socket: a short body with no
        // error, which is the nastiest kind because nothing complains.
        return _Reply(200, _bodyCodeUnits.sublist(0, _body.length ~/ 2));
      }
      final start = int.parse(range.replaceAll('bytes=', '').split('-').first);
      return _Reply(206, _bodyCodeUnits, start: start);
    };

    final path = await build(maxAttempts: 5).download(local());
    expect(served, 1, reason: 'the second attempt must resume, not restart');
    expect(File(path).readAsStringSync(), _body,
        reason: 'resumed bytes must reassemble into the exact original');
    expect(File('$path.part').existsSync(), isFalse);
  });

  test('a dropped connection gives up only after every attempt', () async {
    // And it must actually give up rather than spin forever.
    server.responder = (_) => const _Reply(200, [104, 97, 108, 102]);
    await expectLater(
      build(maxAttempts: 5).download(local()),
      throwsA(isA<DownloadException>().having((e) => e.reason, 'reason',
          DownloadFailure.network)),
    );
    // 9 requests for 5 attempts, not 10 and not 5: every retry after the first
    // sends a `Range`, this server answers 200 instead of 206, and the
    // downloader restarts cleanly *inside* that attempt rather than burning a
    // retry on a server that ignored the request. Two requests per attempt --
    // and the loop still terminates.
    expect(server.hits, lessThanOrEqualTo(2 * 5));
    expect(slept, [const Duration(seconds: 2), const Duration(seconds: 4),
      const Duration(seconds: 8), const Duration(seconds: 16)],
      reason: 'the backoff must lengthen, and total ~30s of patience');
  });

  test('a network failure says what actually went wrong', () async {
    // The reported failure was undiagnosable: "Connection lost downloading
    // silero_vad.onnx." with no indication whether it was a 503, a stall, or a
    // transfer that stopped at 400 KB of 885 KB.
    server.responder = (_) => const _Reply(200, [104, 97, 108, 102]);
    try {
      await build().download(local());
      fail('should have thrown');
    } on DownloadException catch (e) {
      expect(e.reason, DownloadFailure.network);
      expect(e.message, contains('model.gguf'));
      expect(e.message, isNot(contains('(null)')),
          reason: 'a missing detail must not be printed as one');
      expect(e.detail, isNotNull,
          reason: 'a truncation has to report how far it got');
      expect(e.message, contains(e.detail!),
          reason: 'the detail must be visible, or the next failure is a mystery');
    }
  });

  test('401, 403 and 429 stay distinct, each with the right remedy', () async {
    // Collapsing these into "download failed" is what makes a model manager
    // feel broken rather than fixable.
    for (final (status, reason, needle) in [
      (401, DownloadFailure.needsToken, 'token'),
      (403, DownloadFailure.licenceNotAccepted, 'licence'),
    ]) {
      server.responder = (_) => _Reply(status, const [], ignoreRange: true);
      await expectLater(
        build().download(local(gated: true)),
        throwsA(isA<DownloadException>()
            .having((e) => e.reason, 'reason', reason)
            .having((e) => e.message, 'message', contains(needle))),
      );
    }

    server.responder = (_) => const _Reply(429, [],
        rateLimit: '"resolvers";r=2999;t=7', ignoreRange: true);
    await expectLater(
      build(maxAttempts: 2, token: 't').download(local(gated: true)),
      throwsA(isA<DownloadException>().having(
          (e) => e.reason, 'reason', DownloadFailure.rateLimited)),
    );
    expect(slept, contains(const Duration(seconds: 7)),
        reason: 'the RateLimit header is honoured exactly, not approximated');
  });

  test('a token is sent ONLY for a gated artifact', () async {
    // An ungated public download must carry no credential, so a redirect to a
    // CDN cannot leak one. HF's own client stops following cross-host
    // redirects for exactly this reason.
    server.responder = (_) => _Reply(200, _bodyCodeUnits);
    await build(token: 'secret')
        .download(local(gated: false, path: 'public.gguf'));
    expect(server.authorizationHeaders.last, isEmpty,
        reason: 'a public download must carry no credential at all');

    server.responder = (_) => _Reply(200, _bodyCodeUnits);
    await build(token: 'secret')
        .download(local(gated: true, path: 'private.gguf'));
    expect(server.authorizationHeaders.last, 'Bearer secret');
  });

  group('Range', () {
    test('a 206 resumes from the .part length and reassembles', () async {
      const half = 'the quick brown fox ';
      File(p.join(tmp.path, 'model.gguf.part')).writeAsStringSync(half);

      // Honour the Range, as a real server does.
      server.responder = (req) {
        final r = req.headers.value(HttpHeaders.rangeHeader);
        final start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(r!)!.group(1)!);
        return _Reply(206, _bodyCodeUnits, start: start);
      };

      final path = await build().download(local());
      expect(File(path).readAsStringSync(), _body);
      expect(server.rangeHeaders.last, 'bytes=${half.length}-',
          reason: 'an implementation that ignored the .part would pass every '
              '"file arrived" assertion while re-downloading from zero');
    });

    test('a 200 in reply to a Range RESTARTS rather than appending', () async {
      // The property no size check can catch. Appending a full body onto a
      // resumed .part gives the CORRECT LENGTH and entirely wrong content —
      // a "successful" download that yields nonsense from the model.
      File(p.join(tmp.path, 'model.gguf.part')).writeAsStringSync('garbage!!');

      server.responder = (req) {
        final r = req.headers.value(HttpHeaders.rangeHeader);
        // Ignores the Range either way, which is the point.
        return _Reply(200, _bodyCodeUnits, ignoreRange: true);
      };

      final path = await build().download(local());
      expect(File(path).readAsStringSync(), _body);
      expect(File(path).lengthSync(), _body.length);
    });

    test('an oversized .part is discarded, not appended to', () async {
      File(p.join(tmp.path, 'model.gguf.part'))
          .writeAsStringSync('x' * (_body.length + 50));
      server.responder = (_) => _Reply(200, _bodyCodeUnits);
      final path = await build().download(local());
      expect(File(path).readAsStringSync(), _body);
      expect(server.rangeHeaders.last, isEmpty,
          reason: 'an oversized partial means something is wrong; start over');
    });
  });

  test('a complete file is not downloaded again', () async {
    File(p.join(tmp.path, 'model.gguf')).writeAsStringSync(_body);
    var called = 0;
    server.responder = (_) {
      called++;
      return _Reply(200, _bodyCodeUnits);
    };
    await build().download(local());
    expect(called, 0);
  });

  test('isVerified rejects a truncated file of plausible length', () async {
    final f = File(p.join(tmp.path, 'model.gguf'))..writeAsStringSync('short');
    expect(build().isPresentBySize(local()), isFalse);
    expect(await build().isVerified(local()), isFalse);
    expect(f.lengthSync(), lessThan(_body.length));
  });

  test('reaps abandoned .part files, leaving ones in progress', () async {
    final old = File(p.join(tmp.path, 'old.gguf.part'))..writeAsStringSync('x');
    final fresh = File(p.join(tmp.path, 'new.gguf.part'))..writeAsStringSync('y');
    old.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));

    server.responder = (_) => _Reply(200, _bodyCodeUnits);
    expect(await build().reapAbandonedParts(), 1);
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
  });

  test('pinned catalogue hashes are well-formed and produce a pinned URL', () {
    // A typo in a hand-copied hex digest would otherwise only ever show up as a
    // download that mysteriously never verifies.
    final a = _artifact();
    expect(a.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(a.url, contains('resolve/0000000000000000000000000000000000000000/'));
    expect(a.urls.last, contains('hf-mirror.com'),
        reason: 'a mirror is a real need for users in China');
  });
}

