// Dev tool: fold custom JSON voice styles into a Supertonic voice bank.
//
// WHY THIS EXISTS
// Supertonic ships its voices as one "bank" file that holds MANY voices, indexed
// by `sid` at synthesis time. The app has always passed sid=0, so it only ever
// used voice 0. This tool appends user-supplied voices so `sid` can address them.
//
// THE FORMAT (read from sherpa-onnx's ParseVoiceStyleFromBinary, not guessed —
// an earlier interleaved guess was wrong and the loader rejected it):
//
//   offset 0   int64 num_speakers        <- dims[0]
//   offset 8   int64 ttl_n        = 50   <- dims[1]
//   offset 16  int64 ttl_dim     = 256   <- dims[2]
//   offset 24  int64 num_speakers        <- dims[3]  MUST equal dims[0]
//   offset 32  int64 dp_n          = 8   <- dims[4]
//   offset 40  int64 dp_dim       = 16   <- dims[5]
//   offset 48  float32[num_speakers * ttl_n * ttl_dim]   ALL the TTL, contiguous
//              float32[num_speakers * dp_n  * dp_dim ]   ALL the DP,  contiguous
//
//   total = 48 + (N*50*256 + N*8*16) * 4
//
// The two regions are PLANAR, not interleaved per voice: every voice's TTL sits
// next to every other voice's TTL, and only then come the DP blocks. Each voice
// still contributes 12,800 TTL + 128 DP floats, just in two separate places.
//
// A user voice JSON is the same data in verbose form:
//   {"style_ttl": {"data": [[[...]]], "dims": [1, 50, 256], "type": "float32"},
//    "style_dp":  {"data": [[[...]]], "dims": [1,  8, 16], "type": "float32"}}
// and flattens to exactly the right float counts.
//
// The bundled bank is never modified: a separate output file is written, so the
// run is reproducible, the diff is a clean new binary, and reverting is deleting
// one file.
//
// Usage:
//   dart run tool/voice_bank_tool.dart \
//     --json "/path/to/voices" [--base assets/models/supertonic/voice.bin]
//                              [--out  assets/models/supertonic/voice_bank.bin]
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 6 int64 dims.
const int headerBytes = 48;

/// One voice's slice of each region.
const int ttlPerVoice = 12800; // 50 * 256
const int dpPerVoice = 128; // 8 * 16

/// `--borrow-dp` gives each appended voice a BUNDLED voice's DP block instead of
/// the one from its own JSON.
///
/// Measured reason, not a guess. The model's duration predictor takes
/// `style_dp` as an input, and it is the ONLY per-voice input to that
/// predictor, so a bad DP makes it budget too few seconds and the sentence gets
/// clipped mid-word. With the supplied voices a 3.4 s line came out as 1.8 s,
/// still audible at the final sample. Isolated with 2-voice probe banks (one
/// bundled control):
///
///   custom TTL + custom DP ............. 1.81 s   truncated
///   custom TTL + bundled DP ............ 3.39 s   matches the control exactly
///   bundled TTL + custom DP ............ 1.81 s   still truncated
///   custom DP transposed / standardised  1.64 / 1.82 s   no help
///
/// The TTL carries the voice itself and is fine; only the DP is unusable.
/// Borrowing costs the appended voices their own speaking rhythm — they inherit
/// the borrowed voice's prosody — which is a trade only the owner can judge by
/// ear, so it is opt-in rather than silent.

class _Voice {
  _Voice(this.name, this.ttl, this.dp);
  final String name;
  final Float32List ttl;
  final Float32List dp;
}

/// Reads the [numSpeakers, ttlN, ttlDim, dpN, dpDim] out of a bank header.
List<int> _readDims(Uint8List bytes) {
  if (bytes.length < headerBytes) {
    throw FormatException('file is only ${bytes.length} bytes');
  }
  final bd = ByteData.sublistView(bytes);
  final dims = <int>[
    for (var i = 0; i < 6; i++) bd.getInt64(i * 8, Endian.little),
  ];
  for (final d in dims) {
    if (d <= 0) throw FormatException('header has a non-positive dim: $dims');
  }
  return dims;
}

/// Flattens `data` (nested to match `dims`) into exactly [want] floats.
Float32List _flatten(Object? decoded, String key, int want) {
  if (decoded is! Map) throw FormatException('missing "$key"');
  final node = decoded[key];
  if (node is! Map) throw FormatException('"$key" is not an object');
  final dims = node['dims'];
  if (dims is! List) throw FormatException('"$key" has no dims');
  var product = 1;
  for (final d in dims) {
    if (d is! int) throw FormatException('"$key" dims not all int');
    product *= d;
  }
  if (product != want) {
    throw FormatException('"$key" dims=$dims -> $product floats, want $want');
  }
  final flat = <double>[];
  void walk(Object? n) {
    if (n is List) {
      for (final v in n) {
        walk(v);
      }
    } else if (n is num) {
      flat.add(n.toDouble());
    } else {
      throw FormatException('"$key" holds a ${n.runtimeType}');
    }
  }

  walk(node['data']);
  if (flat.length != want) {
    throw FormatException('"$key" flattened to ${flat.length}, want $want');
  }
  return Float32List.fromList(flat);
}

_Voice _voiceFromJson(File f) {
  final decoded = jsonDecode(f.readAsStringSync());
  if (decoded is! Map) {
    throw FormatException('top level is not an object');
  }
  return _Voice(
    f.uri.pathSegments.last,
    _flatten(decoded, 'style_ttl', ttlPerVoice),
    _flatten(decoded, 'style_dp', dpPerVoice),
  );
}

Future<int> main(List<String> argv) async {
  String arg(String name, String fallback) {
    for (var i = 0; i < argv.length; i++) {
      if (argv[i] == '--$name' && i + 1 < argv.length) return argv[i + 1];
    }
    return fallback;
  }

  final basePath = arg('base', 'assets/models/supertonic/voice.bin');
  final outPath = arg('out', 'assets/models/supertonic/voice_bank.bin');
  final jsonDir = arg('json', '');
  // See [_borrowDp] for why this exists.
  final borrowDp = argv.contains('--borrow-dp');

  final baseFile = File(basePath);
  if (!baseFile.existsSync()) {
    stderr.writeln('base bank not found: $basePath');
    return 1;
  }
  final base = baseFile.readAsBytesSync();
  final List<int> dims;
  try {
    dims = _readDims(base);
  } catch (e) {
    stderr.writeln('base bank header is not readable: $e');
    return 1;
  }
  // dims = [num_speakers, ttl_n, ttl_dim, num_speakers, dp_n, dp_dim]
  final baseN = dims[0];
  final ttlN = dims[1];
  final ttlD = dims[2];
  final baseN2 = dims[3];
  final dpN = dims[4];
  final dpD = dims[5];
  if (ttlN * ttlD != ttlPerVoice || dpN * dpD != dpPerVoice) {
    stderr.writeln('base bank uses unexpected slice sizes: $dims '
        '(this tool knows 50x256 and 8x16)');
    return 1;
  }
  if (baseN2 != baseN) {
    stderr.writeln('base header dims[3] != dims[0] ($baseN2 vs $baseN)');
    return 1;
  }
  final basePayload = (baseN * ttlPerVoice + baseN * dpPerVoice) * 4;
  if (base.length != headerBytes + basePayload) {
    stderr.writeln('base bank size does not match its own header: '
        '${base.length} vs ${headerBytes + basePayload}');
    return 1;
  }
  stdout.writeln('base: $basePath');
  stdout.writeln('  ${base.length} bytes, $baseN voices, dims=$dims');

  // --- collect the extras ----------------------------------------------------
  final extras = <_Voice>[];
  if (jsonDir.isNotEmpty) {
    final dir = Directory(jsonDir);
    if (!dir.existsSync()) {
      stderr.writeln('json dir not found: $jsonDir');
      return 1;
    }
    final files = dir.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      if (!f.path.toLowerCase().endsWith('.json')) continue;
      try {
        extras.add(_voiceFromJson(f));
        stdout.writeln('  + ${f.uri.pathSegments.last}: OK');
      } catch (e) {
        // One bad file must not cost us the others.
        stdout.writeln('  ! ${f.uri.pathSegments.last}: SKIPPED ($e)');
      }
    }
  }
  if (extras.isEmpty) {
    stderr.writeln('no usable custom voices — nothing to do');
    return 1;
  }

  // --- split the base into its two planar regions ----------------------------
  final baseTtl = Float32List.view(
      Uint8List.fromList(base.sublist(headerBytes, headerBytes + baseN * ttlPerVoice * 4))
          .buffer);
  final baseDp = Float32List.view(
      Uint8List.fromList(base.sublist(headerBytes + baseN * ttlPerVoice * 4))
          .buffer);

  // --- write the new bank ----------------------------------------------------
  final total = baseN + extras.length;
  final out = BytesBuilder();

  final header = ByteData(headerBytes);
  header.setInt64(0, total, Endian.little); // dims[0] num_speakers
  header.setInt64(8, ttlN, Endian.little);
  header.setInt64(16, ttlD, Endian.little);
  header.setInt64(24, total, Endian.little); // dims[3] MUST match dims[0]
  header.setInt64(32, dpN, Endian.little);
  header.setInt64(40, dpD, Endian.little);
  out.add(header.buffer.asUint8List());

  // TTL region: every voice, in order.
  out.add(_asBytes(baseTtl));
  for (final v in extras) {
    out.add(_asBytes(v.ttl));
  }
  // DP region: every voice, in order. `baseDp` is the whole region, so a
  // borrowed block is this voice's 128-float slice of it.
  out.add(_asBytes(baseDp));
  for (var i = 0; i < extras.length; i++) {
    final dp = borrowDp
        ? Float32List.sublistView(
            baseDp, (i % baseN) * dpPerVoice, (i % baseN + 1) * dpPerVoice)
        : extras[i].dp;
    out.add(_asBytes(dp));
  }

  final result = out.toBytes();
  final expected = headerBytes +
      (total * ttlPerVoice + total * dpPerVoice) * 4;
  if (result.length != expected) {
    stderr.writeln('internal error: built ${result.length}, expected $expected');
    return 1;
  }
  // Read the header back the way the loader will, as a self-check.
  final check = _readDims(result);
  if (check[0] != total || check[3] != total) {
    stderr.writeln('internal error: wrote header $check, expected $total');
    return 1;
  }

  final outFile = File(outPath);
  await outFile.parent.create(recursive: true);
  await outFile.writeAsBytes(result, flush: true);

  stdout.writeln('');
  stdout.writeln('wrote $outPath');
  stdout.writeln('  ${result.length} bytes, $total voices, dims=$check');
  stdout.writeln('  sid 0..$baseN are the bundled ones, $baseN..$total are custom');
  return 0;
}

Uint8List _asBytes(Float32List xs) {
  final b = Uint8List(xs.length * 4);
  ByteData.sublistView(b).setFloat32(0, 0, Endian.little);
  Float32List.view(b.buffer).setAll(0, xs);
  return b;
}
