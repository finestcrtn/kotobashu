// Thin, typed dart:ffi bindings for TinyASR's C API (tinyasr.h + tinylid.h, ABI v10).
//
// This file contains no state and no policy: it maps the C functions one to
// one and is the only file that needs touching if upstream changes structs or
// signatures. All lifetime, language and memory decisions live in
// [TinyAsrNative].
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

class TinyAsrBindings {
  TinyAsrBindings._(this._lib)
      : version = _lib.lookupFunction<Uint32 Function(), int Function()>(
            'tinyasr_version'),
        loadFile = _lib.lookupFunction<
            Pointer<Void> Function(
                Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Size),
            Pointer<Void> Function(
                Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int)>(
            'tinyasr_load_file'),
        freeModels = _lib.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('tinyasr_free'),
        langCount = _lib.lookupFunction<Uint32 Function(Pointer<Void>),
            int Function(Pointer<Void>)>('tinyasr_lang_count'),
        lang = _lib.lookupFunction<
            Pointer<Utf8> Function(Pointer<Void>, Uint32),
            Pointer<Utf8> Function(Pointer<Void>, int)>('tinyasr_lang'),
        setThreads = _lib.lookupFunction<
            Void Function(Pointer<Void>, Uint32),
            void Function(Pointer<Void>, int)>('tinyasr_set_threads'),
        fileNew = _lib.lookupFunction<
            Pointer<Void> Function(
                Pointer<Void>, Pointer<Utf8>, Uint32, Pointer<Utf8>, Size),
            Pointer<Void> Function(
                Pointer<Void>, Pointer<Utf8>, int, Pointer<Utf8>, int)>(
            'tinyasr_file_new'),
        filePush = _lib.lookupFunction<
            Void Function(Pointer<Void>, Pointer<Float>, Size),
            void Function(Pointer<Void>, Pointer<Float>, int)>(
            'tinyasr_file_push'),
        fileFinish = _lib.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('tinyasr_file_finish'),
        fileNext = _lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>),
            Pointer<Utf8> Function(Pointer<Void>)>('tinyasr_file_next'),
        fileFree = _lib.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('tinyasr_file_free'),
        sessionNew = _lib.lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>,
                Uint32, Int32, Pointer<Utf8>, Size),
            Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>,
                int, int, Pointer<Utf8>, int)>('tinyasr_session_new'),
        sessionPush = _lib.lookupFunction<
            Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Size),
            Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int)>(
            'tinyasr_session_push'),
        sessionFinish = _lib.lookupFunction<
            Pointer<Utf8> Function(Pointer<Void>),
            Pointer<Utf8> Function(Pointer<Void>)>('tinyasr_session_finish'),
        sessionFree = _lib.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('tinyasr_session_free'),
        lidLoad = _lib.lookupFunction<
            Pointer<Void> Function(Pointer<Uint8>, Size),
            Pointer<Void> Function(Pointer<Uint8>, int)>('tinylid_load'),
        lidFree = _lib.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('tinylid_free'),
        lidNumLanguages = _lib.lookupFunction<Uint32 Function(Pointer<Void>),
            int Function(Pointer<Void>)>('tinylid_num_languages'),
        lidLanguage = _lib.lookupFunction<
            Pointer<Utf8> Function(Pointer<Void>, Uint32),
            Pointer<Utf8> Function(Pointer<Void>, int)>('tinylid_language'),
        lidPredict = _lib.lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Float>, Size, Uint32, Int32,
                Pointer<Float>),
            int Function(Pointer<Void>, Pointer<Float>, int, int, int,
                Pointer<Float>)>('tinylid_predict'),
        lidRestrict = _lib.lookupFunction<
            Int32 Function(
                Pointer<Void>, Pointer<Float>, Pointer<Utf8>, Pointer<Float>),
            int Function(Pointer<Void>, Pointer<Float>, Pointer<Utf8>,
                Pointer<Float>)>('tinylid_restrict'),
        lidSetThreads = _lib.lookupFunction<
            Void Function(Pointer<Void>, Uint32),
            void Function(Pointer<Void>, int)>('tinylid_set_threads'),
        lidSetVad = _lib.lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Uint8>, Size),
            int Function(Pointer<Void>, Pointer<Uint8>, int)>('tinylid_set_vad'),
        lidSpeech = _lib.lookupFunction<
            Int64 Function(Pointer<Void>, Pointer<Float>, Size, Pointer<Float>),
            int Function(Pointer<Void>, Pointer<Float>, int,
                Pointer<Float>)>('tinylid_speech'),
        lidSpeechRanges = _lib.lookupFunction<
            Int64 Function(Pointer<Void>, Pointer<Float>, Size, Int32, Int32,
                Pointer<Int64>, Pointer<Int64>, Size),
            int Function(Pointer<Void>, Pointer<Float>, int, int, int,
                Pointer<Int64>, Pointer<Int64>, int)>('tinylid_speech_ranges');

  final DynamicLibrary _lib;

  final int Function() version;
  final Pointer<Void> Function(
          Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int) loadFile;
  final void Function(Pointer<Void>) freeModels;
  final int Function(Pointer<Void>) langCount;
  final Pointer<Utf8> Function(Pointer<Void>, int) lang;
  final void Function(Pointer<Void>, int) setThreads;

  final Pointer<Void> Function(
      Pointer<Void>, Pointer<Utf8>, int, Pointer<Utf8>, int) fileNew;
  final void Function(Pointer<Void>, Pointer<Float>, int) filePush;
  final void Function(Pointer<Void>) fileFinish;
  final Pointer<Utf8> Function(Pointer<Void>) fileNext;
  final void Function(Pointer<Void>) fileFree;

  final Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>,
      int, int, Pointer<Utf8>, int) sessionNew;
  final Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int) sessionPush;
  final Pointer<Utf8> Function(Pointer<Void>) sessionFinish;
  final void Function(Pointer<Void>) sessionFree;

  final Pointer<Void> Function(Pointer<Uint8>, int) lidLoad;
  final void Function(Pointer<Void>) lidFree;
  final int Function(Pointer<Void>) lidNumLanguages;
  final Pointer<Utf8> Function(Pointer<Void>, int) lidLanguage;
  final int Function(Pointer<Void>, Pointer<Float>, int, int, int,
      Pointer<Float>) lidPredict;
  final int Function(Pointer<Void>, Pointer<Float>, Pointer<Utf8>,
      Pointer<Float>) lidRestrict;
  final void Function(Pointer<Void>, int) lidSetThreads;
  final int Function(Pointer<Void>, Pointer<Uint8>, int) lidSetVad;
  final int Function(Pointer<Void>, Pointer<Float>, int, Pointer<Float>)
      lidSpeech;
  final int Function(Pointer<Void>, Pointer<Float>, int, int, int,
      Pointer<Int64>, Pointer<Int64>, int) lidSpeechRanges;

  static TinyAsrBindings open(String libraryPath) =>
      TinyAsrBindings._(DynamicLibrary.open(libraryPath));
}

/// Copies a NUL-terminated UTF-8 string returned by the C library.
String readCString(Pointer<Utf8> p) =>
    p == nullptr ? '' : p.toDartString();

/// Copies a Float32List into native memory for the duration of a call.
Pointer<Float> allocFloats(Float32List src) {
  final p = calloc<Float>(src.length);
  p.asTypedList(src.length).setAll(0, src);
  return p;
}
