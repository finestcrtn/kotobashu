import 'dart:typed_data';

/// Wraps float samples in a canonical 44-byte RIFF/WAVE header.
///
/// Lives in its own file so the speech worker and the offline voice tooling
/// (`tool/voice_probe.dart`) emit byte-identical WAVs — a comparison between
/// two synthesis runs is only meaningful if the containers are identical.
Uint8List encodeWav(Float32List samples, int sampleRate) {
  final numSamples = samples.length;
  final byteRate = sampleRate * 2;
  final dataSize = numSamples * 2;
  final fileSize = 36 + dataSize;

  final header = ByteData(44);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  header.setUint32(4, fileSize, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little); // PCM chunk size
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 1, Endian.little); // mono
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, 2, Endian.little); // block align
  header.setUint16(34, 16, Endian.little); // bits per sample
  ascii(36, 'data');
  header.setUint32(40, dataSize, Endian.little);

  final result = Uint8List(44 + dataSize);
  result.setRange(0, 44, header.buffer.asUint8List());

  final pcm = ByteData.sublistView(result);
  for (var i = 0; i < numSamples; i++) {
    pcm.setInt16(
      44 + i * 2,
      (samples[i].clamp(-1.0, 1.0) * 32767).toInt(),
      Endian.little,
    );
  }
  return result;
}
