/* Kotoba TinyASR shared-library shim.
 *
 * tinyasr's C API is distributed as a Rust static library (libtinyasr.a), which
 * dart:ffi cannot open directly. Linking this translation unit with
 * `-Wl,--whole-archive libtinyasr.a` produces a shared library that re-exports
 * every tinyasr_* / tinylid_* symbol from include/tinyasr.h and include/tinylid.h.
 *
 * No logic lives here: the upstream C headers are the contract.
 */
#include "tinyasr.h"
#include "tinylid.h"
