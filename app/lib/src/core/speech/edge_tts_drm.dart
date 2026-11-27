// The `Sec-MS-GEC` query parameter Microsoft's Edge speech endpoint requires.
//
// A direct, dependency-free port of the (deliberately obfuscated) v2 token
// generator in `rany2/edge-tts`, `src/edge_tts/drm.py`. Nothing here is a
// secret: the trusted client token below is the public token shipped in Edge
// itself, and the algorithm only mixes it with the current time rounded down to
// five minutes. The MIME-typed hash exists to make casual scraping harder, not
// to authenticate a user.
//
// BigInt is used throughout. Python's ints are arbitrary precision; Dart's
// native ints are 64-bit and several intermediate products here exceed that,
// so reproducing Python's arithmetic with `int` would silently diverge. Token
// generation happens once per request, so the cost is irrelevant.
library;

import 'dart:typed_data';

/// Public token hardcoded into the Edge browser's speech extension.
const String kEdgeTrustedClientToken = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';

/// Value sent as `Sec-MS-GEC-Version`. Tied to an Edge Chromium release.
const String kEdgeGecVersion = '2-143.0.3650.75';

final BigInt _mask = BigInt.from(0xFFFFFFFF);

BigInt _m(BigInt v) => v & _mask;

BigInt _rol16(BigInt value) {
  final v = _m(value);
  return _m((v << 16) | (v >> 16));
}

// NOTE: upstream's sigma helpers are tweaked on purpose (<< 14 / << 13 where
// textbook SHA-256 would shift right). They are part of Microsoft's token
// algorithm, not a typo to "fix".
BigInt _sigma0(BigInt v) =>
    _m((v >> 7) ^ (v << 25) ^ (v >> 18) ^ (v << 14) ^ (v >> 3));

BigInt _sigma1(BigInt v) =>
    _m((v >> 17) ^ (v << 15) ^ (v >> 19) ^ (v << 13) ^ (v >> 10));

const List<int> _initial = [
  0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
  0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
];

const List<int> _state = [
  0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A,
  0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2,
];

const List<int> _schedule = [
  0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA, 0xA622EE8C, 0xD1DD9491,
  0xC0DD25A0, 0xF9E70AB6, 0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33,
  0xD258B060, 0x72766564,
];

const int _adjustment = 0xC9DC06A7;
const int _sigma0Adjustment = 0x059C0B80;
const int _sigma1Adjustment = 0x000B92C0;

const List<int> _k = [
  0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1,
  0x923F82A4, 0xAB1C5ED5, 0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3,
  0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174, 0xE49B69C1, 0xEFBE4786,
  0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
  0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147,
  0x06CA6351, 0x14292967, 0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13,
  0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85, 0xA2BFE8A1, 0xA81A664B,
  0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
  0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A,
  0x5B9CCA4F, 0x682E6FF3, 0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208,
  0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
];

const List<List<int>> _cs64Coefficients = [
  [0xE82E91B1, 0xB32700D0],
  [0x44DE24C6, 0x88DFF51D],
  [0x3BEB65BC, 0x29514038],
  [0xC89C5933, 0xB328CBDF],
  [0x8D1EC211, 0xD405B4D5],
  [0x314EF5D5, 0x26E55F3C],
  [0xE92491B1, 0x607801C6],
  [0xF0A5B9D5, 0x82B2C1FB],
  [0x06064CF3, 0xFA51A3DA],
  [0xDA79FA60, 0x207CC464],
  [0xBED20560, 0x3C3C74F3],
  [0x89F9C9F8, 0xD2D14B61],
  [0x35FA38C6, 0xBB04A2C1],
  [0xCB49E3C6, 0xC5626167],
];
const int _cs64Factor = 0x82893933;
const int _cs64Adjustment0 = 0xF2F90B1A;
const int _cs64Adjustment1 = 0x0B1A0000;

/// 32-bit right rotation. Upstream gets this from `x * 0x100000001` followed
/// by a shift; doing the same explicitly is clearer and identical.
BigInt _rotr(BigInt v, int n) => _m((v >> n) | (v << (32 - n)));

BigInt _bigSigma1(BigInt x) =>
    _m(_rotr(x, 6) ^ _rotr(x, 11) ^ _rotr(x, 25));
BigInt _bigSigma0(BigInt x) =>
    _m(_rotr(x, 2) ^ _rotr(x, 13) ^ _rotr(x, 22));

/// Runs 64 SHA-256 rounds, optionally resuming inside the first block.
List<BigInt> _rounds(List<BigInt> state, List<BigInt> words,
    [int firstRound = 0]) {
  var a = state[0], b = state[1], c = state[2], d = state[3];
  var e = state[4], f = state[5], g = state[6], h = state[7];
  final resumed = firstRound == 14;
  for (var i = firstRound; i < 64; i++) {
    final k = (resumed && i == 14) ? _adjustment : _k[i];
    final t1 = _m(h + _bigSigma1(e) + (g ^ (e & (f ^ g))) +
        BigInt.from(k) + words[i]);
    final t2 = _m(_bigSigma0(a) + ((a & b) | (c & (a | b))));
    h = g;
    g = f;
    f = e;
    e = _m(d + t1);
    d = c;
    c = b;
    b = a;
    a = _m(t1 + t2);
  }
  return [a, b, c, d, e, f, g, h];
}

void _expand(List<BigInt> words, [int firstWord = 16]) {
  for (var i = firstWord; i < 64; i++) {
    words.add(_m(_sigma1(words[i - 2]) +
        words[i - 7] +
        _sigma0(words[i - 15]) +
        words[i - 16]));
  }
}

BigInt _beBytes(Uint8List bytes, int offset, int count) {
  var v = 0;
  for (var i = 0; i < count; i++) {
    v = (v << 8) | bytes[offset + i];
  }
  return BigInt.from(v);
}

List<BigInt> _sha256Init(Uint8List data) {
  final words = <BigInt>[
    ...List<BigInt>.filled(14, BigInt.zero),
    _beBytes(data, 0, 3),
    _beBytes(data, 3, 4),
  ];
  for (var i = 16; i < 30; i++) {
    var value = BigInt.from(_schedule[i - 16]);
    if (i - 2 >= 14) {
      value += i == 16
          ? (_sigma1(words[i - 2]) ^ BigInt.from(_sigma1Adjustment))
          : _sigma1(words[i - 2]);
    }
    if (i - 7 >= 14) value += words[i - 7];
    if (i - 15 >= 14) {
      value += i == 29
          ? (_sigma0(words[i - 15]) ^ BigInt.from(_sigma0Adjustment))
          : _sigma0(words[i - 15]);
    }
    words.add(_m(value));
  }
  words.add(_m(_sigma1(words[28]) +
      words[23] +
      _sigma0(words[15]) +
      words[14] +
      BigInt.from(_adjustment) -
      BigInt.from(_k[14])));
  _expand(words, 31);
  final working = _rounds(
    _state.map((v) => BigInt.from(v)).toList(),
    words,
    14,
  );
  return List.generate(8, (i) => _m(BigInt.from(_initial[i]) + working[i]));
}

List<int> _padded(Uint8List data, {required bool skipSeven}) {
  final length = 57 + data.length;
  final tail = <int>[...(skipSeven ? data.sublist(7) : data), 0x80];
  tail.addAll(List<int>.filled((55 - length) % 64, 0));
  final bitLength = BigInt.from(length * 8);
  for (var shift = 56; shift >= 0; shift -= 8) {
    tail.add((bitLength >> shift).toInt() & 0xFF);
  }
  return tail;
}

Uint8List _digest(Uint8List data, {required bool skipSeven}) {
  final tail = _padded(data, skipSeven: skipSeven);
  var state = skipSeven
      ? _sha256Init(data)
      : _initial.map((v) => BigInt.from(v)).toList();
  for (var off = 0; off < tail.length; off += 64) {
    final words = List<BigInt>.generate(
      16,
      (i) => _beBytes(Uint8List.fromList(tail.sublist(off + i * 4, off + i * 4 + 4)), 0, 4),
    );
    _expand(words);
    final working = _rounds(state, words);
    state = List.generate(8, (i) => _m(state[i] + working[i]));
  }
  final out = Uint8List(32);
  for (var i = 0; i < 8; i++) {
    final v = state[i].toInt();
    out[i * 4] = (v >> 24) & 0xFF;
    out[i * 4 + 1] = (v >> 16) & 0xFF;
    out[i * 4 + 2] = (v >> 8) & 0xFF;
    out[i * 4 + 3] = v & 0xFF;
  }
  return out;
}

List<BigInt> _le32Even(Uint8List data) {
  final padded = <int>[...data];
  while (padded.length % 4 != 0) {
    padded.add(0);
  }
  final words = <BigInt>[];
  for (var i = 0; i < padded.length; i += 4) {
    words.add(BigInt.from(padded[i] |
        (padded[i + 1] << 8) |
        (padded[i + 2] << 16) |
        (padded[i + 3] << 24)));
  }
  if (words.length.isOdd) words.add(BigInt.zero);
  return words;
}

BigInt _le32At(Uint8List bytes, int offset) => BigInt.from(
      bytes[offset] |
          (bytes[offset + 1] << 8) |
          (bytes[offset + 2] << 16) |
          (bytes[offset + 3] << 24),
    );

({BigInt a, BigInt b}) _cs64Digest(Uint8List data, Uint8List digest) {
  var keyA = _le32At(digest, 0) | BigInt.one;
  var keyB = _le32At(digest, 4) | BigInt.one;
  final factorA = _m(keyA * BigInt.from(_cs64Factor));
  final factorB = _m(keyB * BigInt.from(_cs64Factor));
  final terms = <BigInt>[];
  final offsets = <BigInt>[];
  for (var i = 0; i < _cs64Coefficients.length; i++) {
    terms.add(_m(BigInt.from(_cs64Coefficients[i][0]) *
        (i.isEven ? factorA : factorB)));
    offsets.add(BigInt.from(_cs64Coefficients[i][1]));
  }
  final prefixed = Uint8List(data.length + 1)
    ..[0] = 0
    ..setRange(1, data.length + 1, data);
  final words = _le32Even(prefixed);
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    var term = w * (i.isEven ? keyA : keyB);
    var offset = _rol16(w) * BigInt.from(i.isEven ? 0xEF0569FB : 0xC31713DB);
    if (i == 0) {
      term += BigInt.from(_cs64Adjustment0) * factorA;
      offset += BigInt.from(_cs64Adjustment1);
    }
    terms.add(_m(term));
    offsets.add(_m(offset));
  }
  var swapAcc = BigInt.zero;
  var swapLast = BigInt.zero;
  var state = BigInt.zero;
  var acc = BigInt.zero;
  for (var i = 0; i < terms.length; i += 2) {
    final x = terms[i], y = terms[i + 1];
    var t = _rol16(_m(offsets[i] + x));
    var q = _m(t * BigInt.from(0x76F50F34));
    swapAcc = _m(swapAcc + _m(_rol16(q) * BigInt.from(0xC3EFEA97) + q));
    t = _rol16(_m(offsets[i + 1] + y));
    q = _m(t * BigInt.from(0x1881CE3C));
    swapLast = _m(_rol16(q) * BigInt.from(0x35BD1EC9) + q);
    swapAcc = _m(swapAcc + swapLast);

    state = _m(state * keyA + x);
    state = _m(_rol16(state) * BigInt.from(0xCF98B111));
    state = _m(_rol16(state) * BigInt.from(0x87085B9F));
    state = _m(_rol16(state) * BigInt.from(0x12CEB96D));
    state = _m(_rol16(state) * BigInt.from(0x257E1D83));
    acc = _m(acc + state);
    t = _m(state * keyB + y);
    t = _m(_rol16(t) * BigInt.from(0xA27416F5));
    t = _m(_rol16(t) * BigInt.from(0xD38396FF));
    state = _m(_rol16(_m(_rol16(t) * BigInt.from(0x7C932B89))) *
        BigInt.from(0xBFA49F69));
    acc = _m(acc + state);
  }
  return (a: _m(swapLast ^ state), b: _m(swapAcc ^ acc));
}

/// Hex of a 32-bit word, least-significant byte first (`struct.pack('<I', v)`).
String _hex32Le(BigInt value) {
  final sb = StringBuffer();
  for (var i = 0; i < 4; i++) {
    sb.write(((value >> (i * 8)) & BigInt.from(0xFF)).toInt()
        .toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString().toUpperCase();
}

/// Hex of raw digest bytes, in their original order.
String _hexBytes(Uint8List bytes) => bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join()
    .toUpperCase();

/// Generates the v2 `Sec-MS-GEC` token for [unixSeconds] (defaults to now).
///
/// [clockSkewSeconds] is added before rounding, so a machine whose clock is
/// wrong can correct itself from the server's `Date` header and retry.
String generateEdgeGecToken({
  double? unixSeconds,
  double clockSkewSeconds = 0,
}) {
  final salt = _saltFor(unixSeconds, clockSkewSeconds);
  final digest = _digest(salt, skipSeven: true);
  final cs = _cs64Digest(salt, digest);
  final csHex = _hex32Le(cs.a) + _hex32Le(cs.b);
  return '$csHex-${_hexBytes(digest)}';
}

Uint8List _saltFor(double? unixSeconds, double clockSkewSeconds) {
  final seconds = unixSeconds ??
      DateTime.now().toUtc().microsecondsSinceEpoch / 1000000.0;
  var ticks = seconds + clockSkewSeconds + 11644473600;
  ticks -= ticks % 300;
  // Python multiplies by the float `S_TO_NS / 100` (1e7). Keeping this as a
  // double is deliberate: above 2^53 the float rounds the low bits, and the
  // server computes its token the same way. Integer arithmetic would differ.
  final nticks = BigInt.from(ticks * 10000000.0);
  return Uint8List.fromList('$nticks$kEdgeTrustedClientToken'.codeUnits);
}

