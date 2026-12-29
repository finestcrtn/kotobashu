// 31-language manifest audit for TinyASR.
//
// Usage:
//   KOTOBA_TINYASR_LIB=engines/tinyasr/linux-x64/libkotoba_tinyasr.so \
//   KOTOBA_TINYASR_MODELS=/path/to/models \
//   dart run tool/tinyasr_audit.dart
//
// Verifies every one of the 31 app languages resolves to a pack present on
// disk, that the pack loads, that the model actually carries the language
// code, and that a tinyasr_file session can be created for it.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:kotoba/src/core/models/tinyasr_manifest.dart';
import 'package:kotoba/src/core/stt/tinyasr_ffi.dart';

void main() {
  final env = Platform.environment;
  final lib = env['KOTOBA_TINYASR_LIB'];
  final models = env['KOTOBA_TINYASR_MODELS'];
  if (lib == null || models == null) {
    stderr.writeln(
        'Set KOTOBA_TINYASR_LIB and KOTOBA_TINYASR_MODELS.');
    exit(2);
  }
  final b = TinyAsrBindings.open(lib);
  final vadPath = '$models/${TinyAsrManifest.sileroVad.localName}';
  if (!File(vadPath).existsSync()) {
    stderr.writeln('missing $vadPath');
    exit(1);
  }
  var failures = 0;
  final vadUtf8 = vadPath.toNativeUtf8();
  try {
    for (final pack in TinyAsrManifest.packs) {
      final asrPath = '$models/${pack.localName}';
      final file = File(asrPath);
      if (!file.existsSync()) {
        stdout.writeln('FAIL ${pack.name}: missing $asrPath');
        failures++;
        continue;
      }
      final asrUtf8 = asrPath.toNativeUtf8();
      final err = calloc<Uint8>(512).cast<Utf8>();
      try {
        final m = b.loadFile(asrUtf8, vadUtf8, err, 512);
        if (m == nullptr) {
          stdout.writeln('FAIL ${pack.name}: load error ${readCString(err)}');
          failures++;
          continue;
        }
        final codes = <String>[
          for (var i = 0; i < b.langCount(m); i++)
            readCString(b.lang(m, i)),
        ];
        for (final lang in pack.languages) {
          if (!codes.contains(lang)) {
            stdout.writeln('FAIL ${pack.name}: model lacks language $lang '
                '(has $codes)');
            failures++;
            continue;
          }
          final langUtf8 = lang.toNativeUtf8();
          final err2 = calloc<Uint8>(512).cast<Utf8>();
          try {
            final f = b.fileNew(m, langUtf8, 0, err2, 512);
            if (f == nullptr) {
              stdout.writeln('FAIL ${pack.name}/$lang: file_new '
                  '${readCString(err2)}');
              failures++;
            } else {
              b.fileFree(f);
              stdout.writeln('OK   ${pack.name}/$lang');
            }
          } finally {
            calloc.free(langUtf8);
            calloc.free(err2);
          }
        }
        b.freeModels(m);
      } finally {
        calloc.free(asrUtf8);
        calloc.free(err);
      }
    }
  } finally {
    calloc.free(vadUtf8);
  }
  if (failures > 0) {
    stderr.writeln('$failures failure(s)');
    exit(1);
  }
  stdout.writeln('All ${TinyAsrManifest.packs.length} packs / '
      '${TinyAsrManifest.languages.length} languages OK.');
}
