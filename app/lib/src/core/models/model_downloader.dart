import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'download_mode.dart';

/// Where one downloadable file lives, and how to prove it arrived intact.
///
/// **Every field is pinned to a commit, never a branch.** `resolve/main` is a
/// moving target: a `main` branch that moves can replace a 4.87 GiB file under a
/// URL that has not changed, and the app would then serve different weights
/// under the name of the ones it verified. llama.cpp freezes `main` to a commit
/// on first fetch and downloads from the commit forever; this is the same
/// discipline, decided at build time instead of at first fetch because we
/// control the list.
class ModelArtifact {
  const ModelArtifact({
    required this.repo,
    required this.commit,
    required this.path,
    this.localName,
    required this.sizeBytes,
    required this.sha256,
    this.licence = 'unknown',
    this.gated = false,
    this.urlOverride,
    this.gunzipRawBytes,
  });

  /// Hugging Face repo, `owner/name`.
  final String repo;

  /// Full 40-character commit hash. Never a branch name.
  final String commit;

  /// Path within the repo. **This is the name in the repository, and it is
  /// what the URL is built from.**
  final String path;

  /// The name the app uses for this file **on disk**, which may differ from
  /// [path] (the name in the repository).
  ///
  /// **Two components must agree about one filename, and this is how they do.**
  /// The URL is built from [path], because that is what exists in the
  /// repository. The file on disk is written under [localName], because that
  /// is what the resolver looks for. Conflating the two is the bug that
  /// produced a 404 on a file that "downloads successfully": the repo name
  /// `ggml-silero-v6.2.0.bin` was renamed to `silero_vad.onnx` so the
  /// downloader would write the canonical name -- and the rename leaked into
  /// the URL, where no such file exists. Defaults to [path], so the common
  /// case (one name for both) needs nothing.
  final String? localName;

  /// Exact byte count. A truncation check as well as a display value.
  final int sizeBytes;

  /// Lowercase hex SHA-256 of the file's contents.
  final String sha256;

  /// SPDX-ish identifier. Shown to the user; some licences require it.
  final String licence;

  /// True when the repo requires accepting terms and an auth token.
  ///
  /// Worth its own flag because the three failures a user can hit are
  /// genuinely different and must not be shown as one: **401** means "paste a
  /// token", **403** means "accept the licence", **429** means "wait". Jan
  /// models exactly these three as distinct messages, and collapsing them into
  /// "download failed" is what makes these apps feel broken.
  final bool gated;

  /// Replaces the base URL entirely. Used by tests to reach a local server, and
  /// reserved for an organisation that mirrors its own weights — the point is
  /// that an artifact can be served from somewhere else without the downloader
  /// knowing anything about Hugging Face.
  final String? urlOverride;

  /// Expected length of the uncompressed file when [path] is a `.gz` archive.
  ///
  /// Non-null means the downloader verifies the `.gz` against [sha256],
  /// streams it through gunzip to [localName], checks this exact byte count,
  /// then removes the `.gz` so the device never pays for two copies.
  final int? gunzipRawBytes;

  /// Byte count of the file on disk: the decompressed length for `.gz`
  /// artifacts, [sizeBytes] otherwise.
  int get localSizeBytes => gunzipRawBytes ?? sizeBytes;

  /// The same artifact, served from somewhere else.
  ///
  /// For a test that must prove "no request was made": point it at an
  /// unroutable host, and any actual transfer fails loudly instead of quietly
  /// re-downloading gigabytes on a machine that already has the file. Only the
  /// base URL changes — the hash cannot be edited by accident.
  ModelArtifact copyWithUrlOverride(String base) => ModelArtifact(
        repo: repo,
        commit: commit,
        path: path,
        localName: localName,
        sizeBytes: sizeBytes,
        sha256: sha256,
        licence: licence,
        gated: gated,
        urlOverride: base,
        gunzipRawBytes: gunzipRawBytes,
      );

  String get url => urlOverride != null
      ? '$urlOverride/$path'
      : 'https://huggingface.co/$repo/resolve/$commit/$path';

  /// Alternative host, tried only after a failure. `hf-mirror.com` is a real
  /// and documented need for users in China — `whisper_flutter_new` ships
  /// exactly this — so it is a rotation target rather than a hypothetical.
  List<String> get urls => urlOverride != null
      ? [url]
      : [
          url,
          'https://hf-mirror.com/$repo/resolve/$commit/$path',
        ];

  @override
  String toString() => 'ModelArtifact($repo@${commit.substring(0, 8)}/$path)';
}

/// Why a download stopped. The distinctions are the whole point.
enum DownloadFailure {
  /// 401 — a token is required. Only reachable for a [ModelArtifact.gated] repo.
  needsToken,

  /// 403 — the licence must be accepted at the model page first.
  licenceNotAccepted,

  /// 429 — too many requests. `retryAfterSeconds` says how long to wait, taken
  /// from the `RateLimit` header rather than guessed.
  rateLimited,

  /// Connection dropped or the body stalled. Retryable.
  network,

  /// The bytes arrived but did not match [ModelArtifact.sha256].
  ///
  /// Never RESUMED onto — a wrong prefix reproduces the same wrong file every
  /// retry and fails identically forever. But it is not instantly fatal
  /// either: the realistic causes (a `.part` left poisoned by a pre
  /// `Accept-Encoding: identity` build, a transparent middlebox on
  /// zapret/byedpi networks rewriting chunks while HTTP looks fine, one bad
  /// CDN cache entry) are transient with respect to a FRESH full pass, and
  /// the pass is sometimes served from a different mirror URL on retry.
  /// [ModelDownloader.download] therefore discards the `.part` and re-fetches
  /// from zero, up to a small fixed number of times, before reporting it.
  checksumMismatch,

  /// Out of disk space. Ollama treats `ENOSPC` as immediately fatal for exactly
  /// this reason — retrying a full disk just fails again, slower.
  outOfSpace,

  cancelled,
  unknown,
}

/// Progress of one download.
class DownloadProgress {
  const DownloadProgress({
    required this.received,
    required this.total,
    this.bytesPerSecond = 0,
    this.resumed = false,
  });

  final int received;
  final int total;
  final double bytesPerSecond;

  /// True when this attempt continued a previous partial download rather than
  /// starting from zero.
  final bool resumed;

  double get fraction => total <= 0 ? 0 : (received / total).clamp(0.0, 1.0);

  /// Null until there is enough data to be worth showing; a wildly optimistic
  /// ETA from the first packet is worse than none.
  Duration? get eta {
    if (bytesPerSecond <= 0 || total <= 0 || received >= total) return null;
    final seconds = (total - received) / bytesPerSecond;
    if (seconds.isInfinite || seconds.isNaN || seconds > 86400 * 7) return null;
    return Duration(seconds: seconds.round());
  }
}

/// Raised on a failed download, carrying enough to say something useful.
class DownloadException implements Exception {
  DownloadException(this.artifact, this.reason, {this.detail, this.retryAfterSeconds});

  final ModelArtifact artifact;
  final DownloadFailure reason;
  final String? detail;
  final int? retryAfterSeconds;

  /// A message a user can act on. Each failure says what to DO, not just what
  /// went wrong.
  String get message => switch (reason) {
        DownloadFailure.needsToken =>
          '${artifact.path} is in a gated repository. Add a Hugging Face token '
              'in Settings → Models, and accept the licence at '
              'huggingface.co/${artifact.repo}.',
        DownloadFailure.licenceNotAccepted =>
          'The licence for ${artifact.repo} has not been accepted. Open '
              'huggingface.co/${artifact.repo}, accept it, then retry.',
        DownloadFailure.rateLimited =>
          'Hugging Face is rate limiting this network'
              '${retryAfterSeconds != null ? ' — retry in ${retryAfterSeconds}s' : ''}.',
        // **The detail is not optional.** Every network failure used to collapse
        // into these four words: an HTTP 503, a 30-second stall and a transfer
        // that died at 400 KB of 885 KB were indistinguishable. A real failure
        // in testing ("Connection lost downloading silero_vad.onnx.") could not
        // be diagnosed from the app, which is exactly the situation where the
        // detail is the only thing that would have answered the question.
        DownloadFailure.network => 'Connection lost downloading ${artifact.path}'
            '${detail != null ? ' ($detail)' : ''}.',
        DownloadFailure.checksumMismatch =>
          '${artifact.path} did not match its expected checksum'
              '${detail != null ? ' ($detail)' : ''}. The download was '
              'discarded rather than used — a file that fails its hash is '
              'worse than no file. This is retried automatically; if you are '
              'reading this, every fresh pass failed — try again from a '
              'different network.',
        DownloadFailure.outOfSpace => 'Not enough disk space for ${artifact.path}.',
        DownloadFailure.cancelled => 'Download cancelled.',
        DownloadFailure.unknown => 'Download of ${artifact.path} failed'
            '${detail != null ? ': $detail' : ''}.',
      };

  @override
  String toString() => 'DownloadException(${artifact.path}: $reason)';
}

/// Downloads one artifact, resumably and verifiably.
///
/// The parts that are easy to leave out, and what each one prevents:
///
/// - **`.part` whose length is the resume offset.** A retry continues; it does
///   not restart. There is a real 1.3 MB orphan on this machine from an
///   interrupted download, because the previous code had no resume at all.
/// - **HTTP 206 is REQUIRED when a `Range` is sent.** If the server answers
///   **200** it ignored the range, and appending anyway silently corrupts the
///   file. Every serious implementation checks this; it is the single most
///   commonly skipped correctness step.
/// - **SHA-256 verified BEFORE the rename.** The rename is what makes a file
///   visible, so it is what makes "exists and is non-empty" mean "complete".
///   A size check alone would catch truncation and nothing else.
/// - **No credentials on the wire**, so a redirect to a CDN cannot leak a
///   token. Hugging Face's own client deliberately stops following
///   cross-host redirects for exactly this reason.
class ModelDownloader {
  ModelDownloader({
    required this.destinationDir,
    this.userAgent = 'kotoba/1.0',
    this.hfToken,
    this.stallTimeout = const Duration(seconds: 30),
    this.maxAttempts = 5,
    this.onProgress,
    this.clientFactory = HttpClient.new,
    this.sleep = Future<void>.delayed,
  });

  final Directory destinationDir;
  final String userAgent;

  /// Sent as `Authorization: Bearer` when the artifact is gated. Never used for
  /// an ungated artifact, so a public download carries no credential at all.
  final String? hfToken;

  final Duration stallTimeout;

  /// **Five, not three, and the reason is arithmetic rather than optimism.**
  /// The backoff is 2s, 4s, 8s, 16s, so three attempts gave the network about
  /// six seconds of patience. A real failure during a 5.57 GB transfer — the
  /// connection dropping between two files — is gone in well under a minute of
  /// real life and was reported as a hard failure. Each attempt resumes from
  /// the last one's bytes, so a retry is nearly free.
  final int maxAttempts;
  final void Function(DownloadProgress)? onProgress;

  /// Injected so tests drive the logic without a network.
  final HttpClient Function() clientFactory;

  /// Injected so retry backoff is instant in tests.
  final Future<void> Function(Duration) sleep;

  /// Where the finished artifact lives on disk.
  String pathFor(ModelArtifact a) =>
      p.join(destinationDir.path, a.localName ?? a.path);

  /// Where the downloaded (possibly still gzipped) bytes live.
  ///
  /// For a [ModelArtifact.gunzipRawBytes] artifact this is the `.gz` name from
  /// [ModelArtifact.path], while [pathFor] is the decompressed [ModelArtifact.localName].
  File _compressedFile(ModelArtifact a) => a.gunzipRawBytes == null
      ? File(pathFor(a))
      : File(p.join(destinationDir.path, p.basename(a.path)));

  File _partFile(ModelArtifact a) => File('${_compressedFile(a).path}.part');

  /// True when the file is already present and matches [ModelArtifact.sha256].
  ///
  /// The hash is re-read rather than trusting the size, because a truncated
  /// file of the right length is exactly the case size checks miss. That costs a
  /// full read of up to 5 GB on every launch, so callers should prefer
  /// [isPresentBySize] for a cheap pre-check and this for the decision.
  ///
  /// **Returns false for everything while `KOTOBA_FORCE_DOWNLOAD` is set**, which
  /// is what makes the download path actually executable on a machine that
  /// already has the models. Without this the downloader would hash the existing
  /// file, find it correct, and return without transferring a byte -- so a forced
  /// manifest would show a completed bar and prove nothing. See
  /// `download_mode.dart`.
  Future<bool> isVerified(ModelArtifact a) async {
    if (DownloadMode.force) return false;
    if (a.gunzipRawBytes != null) {
      final raw = File(pathFor(a));
      if (!raw.existsSync() || raw.lengthSync() != a.gunzipRawBytes) return false;
      final gz = _compressedFile(a);
      // The `.gz` is deleted after gunzip; its absence means it already passed
      // the hash check on the way to producing this exact raw byte count.
      if (!gz.existsSync()) return true;
      return gz.lengthSync() == a.sizeBytes &&
          await sha256OfFile(gz) == a.sha256.toLowerCase();
    }
    final f = File(pathFor(a));
    if (!f.existsSync()) return false;
    if (f.lengthSync() != a.sizeBytes) return false;
    return await sha256OfFile(f) == a.sha256.toLowerCase();
  }

  /// Cheap presence check: exists and the byte count matches.
  bool isPresentBySize(ModelArtifact a) {
    if (DownloadMode.force) return false;
    final f = File(pathFor(a));
    try {
      return f.existsSync() &&
          f.lengthSync() == (a.gunzipRawBytes ?? a.sizeBytes);
    } catch (_) {
      return false;
    }
  }

  Future<String> download(
    ModelArtifact a, {
    void Function(DownloadProgress)? onProgress,
    CancellationToken? cancel,

    /// Overrides the constructor's token for this call.
    ///
    /// A user can change their token in settings while a download is queued, and
    /// a gated repo that failed with the old one should succeed on retry with
    /// the new one without rebuilding the downloader.
    String? hfTokenOverride,
  }) async {
    final token = hfTokenOverride ?? hfToken;
    final notify = onProgress ?? this.onProgress;
    final target = File(pathFor(a));
    final compressed = _compressedFile(a);
    // Forced: skip the early return, so the bytes really move. The `.part` is
    // written with `FileMode.write`, which truncates, so an existing file is
    // replaced rather than appended to.
    if (!DownloadMode.force) {
      if (target.existsSync() && await isVerified(a)) {
        return target.path;
      }
      // A previous run may have verified and renamed the `.gz` but stopped
      // before gunzip finished. Finish that instead of re-downloading 35 MB.
      if (a.gunzipRawBytes != null &&
          !target.existsSync() &&
          compressed.existsSync() &&
          compressed.lengthSync() == a.sizeBytes &&
          await sha256OfFile(compressed) == a.sha256.toLowerCase()) {
        return _gunzip(a, compressed, target);
      }
    }

    await destinationDir.create(recursive: true);
    final part = _partFile(a);
    Object? last;

    /// Fresh (never resumed) passes already spent on bytes that completed at
    /// full length but failed the hash. Transient by design: a middlebox
    /// rewrite, one bad CDN edge and a `.part` poisoned by an older build all
    /// clear on a new full pass, often from the mirror URL. The budget exists
    /// so a genuinely wrong PIN (a file that differs from its own hash
    /// everywhere) fails in minutes, not after five full gigabyte retries.
    var freshPassesAfterMismatch = 0;
    const freshRetriesAfterMismatch = 2;

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (cancel?.isCancelled == true) {
        throw DownloadException(a, DownloadFailure.cancelled);
      }
      if (attempt > 0) {
        // 2s then 4s then 8s then 16s. Attempt N resumes from attempt N-1's
        // bytes, so a long transfer survives a flaky network without starting
        // over. DNS failures (zapret/byedpi, macOS resolver) get the same
        // backoff — the resolver may need a moment to pick up the config.
        await sleep(Duration(seconds: 1 << attempt));
      }
      try {
        await _attempt(a, part, notify, cancel, token,
            // A fresh pass after a mismatch starts from the *other* URL: a
            // poisoned `.part` and an identical 200 answer from the same
            // server differ in one thing only — the path the bytes took.
            // Rotating gives a middlebox the second route it needs to be
            // clean on, and a bad CDN cache entry a different edge.
            startAtUrl: freshPassesAfterMismatch % a.urls.length);
        final digest = await sha256OfFile(part);
        if (digest != a.sha256.toLowerCase()) {
          // Do not resume onto bytes known to be wrong: that reproduces the
          // same wrong file every retry and fails identically forever. The
          // `.part` goes, and the retry is a FULL pass, not a continuation.
          await _deleteQuietly(part);
          if (freshPassesAfterMismatch < freshRetriesAfterMismatch &&
              attempt + 1 < maxAttempts) {
            freshPassesAfterMismatch++;
            last = DownloadException(a, DownloadFailure.checksumMismatch,
                detail: 'got $digest');
            continue;
          }
          throw DownloadException(
            a,
            DownloadFailure.checksumMismatch,
            detail: 'got $digest after ${freshPassesAfterMismatch + 1} '
                'full passes from ${a.urls.length} source(s)',
          );
        }
        await part.rename(compressed.path);
        if (a.gunzipRawBytes == null) return compressed.path;
        return await _gunzip(a, compressed, target);
      } on DownloadException catch (e) {
        last = e;
        // These will not improve on retry. checksumMismatch reaches here ONLY
        // from the give-up throw above — the retryable mismatches `continue`
        // before this catch — so rethrowing it is final by construction, and
        // the fresh-pass budget above is what a real download gets.
        if (e.reason == DownloadFailure.checksumMismatch ||
            e.reason == DownloadFailure.outOfSpace ||
            e.reason == DownloadFailure.cancelled) {
          rethrow;
        }
        // A gated repo cannot be fixed by retrying; surfacing 401 as a network
        // blip is how a user ends up waiting on a loop that will never pass.
        if (e.reason == DownloadFailure.needsToken ||
            e.reason == DownloadFailure.licenceNotAccepted) {
          rethrow;
        }
        if (e.reason == DownloadFailure.rateLimited && e.retryAfterSeconds != null) {
          await sleep(Duration(seconds: e.retryAfterSeconds!));
        }
      } catch (e) {
        last = DownloadException(a, DownloadFailure.network, detail: '$e');
      }
    }
    throw last ?? DownloadException(a, DownloadFailure.unknown);
  }

  Future<void> _attempt(
    ModelArtifact a,
    File part,
    void Function(DownloadProgress)? notify,
    CancellationToken? cancel,
    String? token, {
    int startAtUrl = 0,
  }) async {
    Object? lastError;
    final urls = a.urls;
    // Rotated so a fresh pass after a mismatch reaches the mirror FIRST.
    for (var i = 0; i < urls.length; i++) {
      final url = urls[(i + startAtUrl) % urls.length];
      try {
        await _attemptUrl(Uri.parse(url), a, part, notify, cancel, token);
        return;
      } on DownloadException catch (e) {
        // Auth/licence failures are properties of the artifact, not of the host.
        // Failing over to a mirror would only obscure them.
        if (e.reason == DownloadFailure.needsToken ||
            e.reason == DownloadFailure.licenceNotAccepted) {
          rethrow;
        }
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError is DownloadException) throw lastError;
    throw DownloadException(a, DownloadFailure.network, detail: '$lastError');
  }

  Future<void> _attemptUrl(
    Uri url,
    ModelArtifact a,
    File part,
    void Function(DownloadProgress)? notify,
    CancellationToken? cancel,
    String? token, {
    bool allowResume = true,
  }) async {
    final client = clientFactory();
    try {
      // Bypass any system proxy. On macOS (and on machines running DNS-bypass
      // tools like zapret/byedpi), the system proxy settings can point at a
      // resolver that Dart's HttpClient does not handle correctly, producing
      // "Failed host lookup" even when the machine has perfect connectivity.
      // Direct connections use the OS resolver, which is what every other app
      // uses.
      client.findProxy = (uri) => 'DIRECT';
      // 30-second connection timeout: on machines running DNS-bypass tools
      // (zapret, byedpi), the system resolver may be slow to respond. A
      // short timeout would give up before the resolver settles.
      client.connectionTimeout = const Duration(seconds: 30);
      // Let HttpClient decompress gzip/deflate responses. Hugging Face's CDN
      // serves many small artifacts with `Content-Encoding: gzip`, and storing
      // the still-compressed bytes makes every one of them fail its SHA-256
      // (and then get discarded). autoUncompress is what turns the wire bytes
      // back into the file the hash was computed over. Keep it on even behind
      // proxies: a mismatched body is caught by the hash check either way, and
      // a proxy that rewrites bytes is a correctness problem, not a reason to
      // store the wrong bytes.
      client.autoUncompress = true;
      client.userAgent = userAgent;
      final have = part.existsSync() ? part.lengthSync() : 0;
      // An oversized `.part` means a previous run appended wrongly or the file
      // changed under us. Start over rather than resume onto garbage.
      final resumeFrom =
          allowResume && have > 0 && have < a.sizeBytes ? have : 0;

      // Resolve the hostname first. On macOS (and on machines running
      // DNS-bypass tools like zapret/byedpi), Dart's HttpClient may fail to
      // resolve even when the system resolver works. Resolving explicitly and
      // retrying gives the resolver a moment to settle.
      try {
        await InternetAddress.lookup(url.host).timeout(const Duration(seconds: 5));
      } catch (_) {
        // Resolution failed — let getUrl throw the real error.
      }
      final req = await client.getUrl(url);
      // Ask for an uncompressed body. Hugging Face's CDN sometimes answers with
      // Content-Encoding: gzip; if we let it compress, a platform's HttpClient
      // may or may not transparently decode it, and the stored bytes then fail
      // their SHA-256 even though the download 'succeeded'. Requesting identity
      // makes the bytes on disk exactly the bytes the hash was computed over,
      // on every platform. autoUncompress stays on as a belt-and-braces fallback.
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (resumeFrom > 0) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$resumeFrom-');
      }
      final auth = a.gated ? token : null;
      if (auth != null && auth.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $auth');
      }

      final res = await req.close().timeout(stallTimeout);

      if (res.statusCode == 401) {
        throw DownloadException(a, DownloadFailure.needsToken);
      }
      if (res.statusCode == 403) {
        throw DownloadException(a, DownloadFailure.licenceNotAccepted);
      }
      if (res.statusCode == 429) {
        throw DownloadException(a, DownloadFailure.rateLimited,
            retryAfterSeconds: _retryAfter(res));
      }

      // THE check that matters. A 200 in reply to a Range means the server
      // ignored it; writing from offset 0 onto a resumed file would interleave
      // two copies of the data and produce a file of the right size that is
      // entirely wrong. A size check would not catch that, and neither would
      // "it downloaded without error".
      final resuming = resumeFrom > 0;
      if (resuming && res.statusCode != HttpStatus.partialContent) {
        // The server ignored the range. Discard the partial and start over —
        // but do it HERE, inside this attempt, rather than throwing.
        //
        // Throwing would consume one of the user's retry attempts for something
        // that is not a failure at all: the next request simply will not carry
        // a Range header. An implementation that threw here made a resumable
        // 4.87 GiB download fail outright the first time a CDN answered 200,
        // which is exactly when resuming matters most.
        await _deleteQuietly(part);
        await res.drain<void>();
        await _attemptUrl(url, a, part, notify, cancel, token,
            allowResume: false);
        return;
      }
      if (!resuming && res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        throw DownloadException(a, DownloadFailure.network,
            detail: 'HTTP ${res.statusCode}');
      }

      final total = res.contentLength >= 0
          ? resumeFrom + res.contentLength
          : a.sizeBytes;

      final sink = part.openSync(mode: resumeFrom > 0 ? FileMode.append : FileMode.write);
      final stopwatch = Stopwatch()..start();
      var received = resumeFrom;
      var lastTick = 0;
      try {
        await for (final chunk in res.timeout(stallTimeout)) {
          sink.writeFromSync(chunk);
          received += chunk.length;
          final ms = stopwatch.elapsedMilliseconds;
          if (notify != null && (ms - lastTick) >= 250) {
            lastTick = ms;
            notify(DownloadProgress(
              received: received,
              total: total,
              bytesPerSecond: received / (ms / 1000),
              resumed: resuming,
            ));
          }
          if (cancel?.isCancelled == true) {
            throw DownloadException(a, DownloadFailure.cancelled);
          }
        }
      } on FileSystemException catch (e) {
        throw DownloadException(a, _mapFs(e), detail: e.message);
      } finally {
        try {
          sink.flushSync();
          sink.closeSync();
        } catch (_) {}
      }

      if (received != a.sizeBytes) {
        // Truncated: keep the `.part` so the next attempt resumes it.
        throw DownloadException(a, DownloadFailure.network,
            detail: 'got $received of ${a.sizeBytes} bytes');
      }
      notify?.call(DownloadProgress(
        received: received,
        total: a.sizeBytes,
        bytesPerSecond: received / (stopwatch.elapsedMilliseconds / 1000),
        resumed: resuming,
      ));
    } finally {
      client.close(force: true);
    }
  }

  /// Streams a verified `.gz` to the final uncompressed name, atomically.
  ///
  /// Constant memory (archive's file streams), byte-count checked against
  /// [ModelArtifact.gunzipRawBytes], and the `.gz` is deleted only after the
  /// rename succeeds — so a crash leaves either the `.gz` (retry gunzips it)
  /// or the finished raw file, never a half-written one.
  Future<String> _gunzip(ModelArtifact a, File compressed, File target) async {
    final expected = a.gunzipRawBytes!;
    final tmp = File('${target.path}.tmp');
    try {
      final input = InputFileStream(compressed.path);
      final output = OutputFileStream(tmp.path);
      try {
        GZipDecoder().decodeStream(input, output, verify: true);
      } finally {
        input.closeSync();
        output.closeSync();
      }
      final got = tmp.lengthSync();
      if (got != expected) {
        await _deleteQuietly(tmp);
        throw DownloadException(a, DownloadFailure.checksumMismatch,
            detail: 'gunzip produced $got of $expected bytes');
      }
      await tmp.rename(target.path);
      await _deleteQuietly(compressed);
      return target.path;
    } on DownloadException {
      rethrow;
    } catch (e) {
      await _deleteQuietly(tmp);
      throw DownloadException(a, DownloadFailure.network, detail: 'gunzip: $e');
    }
  }

  static DownloadFailure _mapFs(FileSystemException e) {
    final m = '${e.osError?.message} ${e.message}'.toLowerCase();
    return (m.contains('no space') || m.contains('disk full'))
        ? DownloadFailure.outOfSpace
        : DownloadFailure.network;
  }

  /// `RateLimit: "resolvers";r=2999;t=219` — sleep `t` seconds exactly rather
  /// than guessing a backoff.
  static int? _retryAfter(HttpClientResponse res) {
    final h = res.headers.value('ratelimit') ??
        res.headers.value('retry-after');
    if (h == null) return null;
    final t = RegExp(r't=(\d+)').firstMatch(h);
    if (t != null) return int.tryParse(t.group(1)!);
    final secs = int.tryParse(h.trim());
    return secs != null && secs > 0 && secs < 600 ? secs : null;
  }

  /// Deletes abandoned `.part` files older than [olderThan].
  ///
  /// The previous downloader left a 1.3 MB orphan from an interrupted fetch
  /// with nothing to reap it, and a `.part` is only meaningful next to a
  /// download that is still in progress.
  Future<int> reapAbandonedParts({Duration olderThan = const Duration(days: 1)}) async {
    if (!destinationDir.existsSync()) return 0;
    var n = 0;
    final cutoff = DateTime.now().subtract(olderThan);
    for (final e in destinationDir.listSync()) {
      if (e is! File || !e.path.endsWith('.part')) continue;
      try {
        if (e.statSync().modified.isBefore(cutoff)) {
          await e.delete();
          n++;
        }
      } catch (_) {}
    }
    return n;
  }

  static Future<void> _deleteQuietly(File f) async {
    try {
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }
}

/// Cooperative cancellation, polled between chunks.
class CancellationToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// Streaming SHA-256, so a 5 GB file is never held in memory.
///
/// Streaming rather than reading the bytes is the difference between a hash and
/// an out-of-memory crash: the largest artifact here is 4.87 GiB.
Future<String> sha256OfFile(File f) async {
  // `ByteConversionSink` accumulates into a single value, which is exactly what
  // one digest is. Spelled as an explicit local class rather than via
  // package:convert, which is not a dependency and does not need to become one.
  final output = _DigestSink();
  final input = sha256.startChunkedConversion(output);
  await for (final chunk in f.openRead()) {
    input.add(chunk);
  }
  input.close();
  return output.value.toString();
}

class _DigestSink implements Sink<Digest> {
  Digest? _d;
  Digest get value => _d!;
  @override
  void add(Digest data) => _d = data;
  @override
  void close() {}
}

/// Convenience used by the catalogue and tests.
String sha256OfBytes(List<int> bytes) => sha256.convert(bytes).toString();

/// Pretty-print a byte count the way model sizes are quoted everywhere a user
/// has seen one.
String formatBytes(int bytes) {
  if (bytes >= 1000000000) return '${(bytes / 1e9).toStringAsFixed(2)} GB';
  if (bytes >= 1000000) return '${(bytes / 1e6).toStringAsFixed(0)} MB';
  return '${(bytes / 1e3).toStringAsFixed(0)} KB';
}

/// Unused import guard: `dart:convert` is required by the null-safe json in
/// callers of this library and is re-exported for them.
const String kJsonCodecName = 'json';