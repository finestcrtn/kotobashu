// A test that fails when someone reintroduces this developer's home directory
// into the shipping app.
//
// Eight such constants existed, in six files, and they are the single reason the
// app could not run on any other machine. They are trivial to write by accident
// — the path is right there in a previous line, the build works, and the test
// suite is green, because on THIS machine the path is correct.
//
// Nothing in Dart's type system or the linter notices. A test that greps for
// the shape of the mistake is the only thing that does.
//
// Deliberately a text scan rather than a runtime assertion: a constant is
// inlined into the compiled binary and cannot be observed from a test at all.
// `verify_binary.py` already asserts these strings are ABSENT from `libapp.so`,
// and this is the half of that check that runs before the build.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Files under `lib/` are the shipped app. `tool/` and `test/` are development
/// only and are allowed to know about local builds.
const _shippedRoot = 'lib';

void main() {
  test('no absolute home directory path survives in lib/', () {
    // `/home/<someone>/` and `/Users/<someone>/` are the shapes that matter.
    // Windows paths are checked separately below.
    final home = RegExp(r'''['"]/(home|Users)/[^'"\s/]+/''');
    final offenders = <String>[];

    for (final f in _dartFiles(_shippedRoot)) {
      final lines = File(f).readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (_isCode(lines[i]) && home.hasMatch(lines[i])) {
          offenders.add('$f:${i + 1}  ${lines[i].trim()}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason: 'these look machine-specific and will break every other '
          'machine:\n${offenders.join('\n')}',
    );
  });

  test('no Windows drive-letter path in lib/', () {
    final drive = RegExp(r'''['"][A-Za-z]:\\\\''');
    final offenders = <String>[];

    for (final f in _dartFiles(_shippedRoot)) {
      final lines = File(f).readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (_isCode(lines[i]) && drive.hasMatch(lines[i])) {
          offenders.add('$f:${i + 1}  ${lines[i].trim()}');
        }
      }
    }

    expect(offenders, isEmpty,
        reason: 'hardcoded drive letters:\n${offenders.join('\n')}');
  });

  test('no .local/share literal in lib/', () {
    // The XDG path used to be built by hand in `AppStorage`. It is correct on
    // Linux and nowhere else, and it disagreed with the five other call sites
    // that already asked `path_provider`. Re-deriving it by hand is the mistake.
    final offenders = <String>[];
    for (final f in _dartFiles(_shippedRoot)) {
      final lines = File(f).readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (_isCode(lines[i]) && lines[i].contains('.local/share')) {
          offenders.add('$f:${i + 1}  ${lines[i].trim()}');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'use path_provider / AppPaths instead:\n${offenders.join('\n')}');
  });

  test('no API key is committed in lib/', () {
    // Three live OpenRouter keys were hardcoded in `provider_store.dart`. The
    // project's own AGENTS.MD forbids this. A key in a public repository is
    // revoked by the first person to abuse it, for everyone.
    // Dashes are part of the real key format: OpenRouter's are `sk-or-v1-<hex>`,
    // so a character class of `[A-Za-z0-9]` alone does not match them — it stops
    // at the first dash. The first version of this test used that narrower class
    // and would have passed while all three committed keys were in the tree.
    final key = RegExp(r'''sk-[A-Za-z0-9_-]{20,}''');
    final offenders = <String>[];
    for (final f in _dartFiles(_shippedRoot)) {
      final lines = File(f).readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (_isCode(lines[i]) && key.hasMatch(lines[i])) {
          offenders.add('$f:${i + 1}  ${lines[i].trim()}');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'keys must come from the user:\n${offenders.join('\n')}');
  });

  test('the scan actually sees files, so it cannot pass vacuously', () {
    // A guard test that greps zero files always passes. This pins that the
    // walk finds the shipped tree and would notice a violation.
    final files = _dartFiles(_shippedRoot);
    expect(files.length, greaterThan(50),
        reason: 'expected the whole lib/ tree, found ${files.length}');
    expect(files.any((f) => f.endsWith('main.dart')), isTrue);

    // And prove the regexes fire on the shapes they are meant to catch.
    expect(RegExp(r'''['"]/(home|Users)/[^'"\s/]+/''').hasMatch("'/home/someone/x.gguf'"),
        isTrue);
    // A shaped fake: long enough to match the guard, but not a credential.
    expect(RegExp(r'''sk-[A-Za-z0-9_-]{20,}''')
            .hasMatch("'sk-or-v1-000000000000000000000000000000000000000000000000'"),
        isTrue,
        reason: 'the real OpenRouter key format must be caught');
  });
}

/// True when [line] is code rather than a comment.
///
/// Comments are exempt on purpose. Several of these constants are now *named* in
/// doc comments precisely so a reader learns why they are forbidden — and a
/// guard that flagged its own explanation would have to be weakened to pass.
/// What must not exist is a path in a position the compiler will act on.
bool _isCode(String line) {
  final t = line.trimLeft();
  return !t.startsWith('//') && !t.startsWith('///') && !t.startsWith('*');
}

List<String> _dartFiles(String root) {
  final dir = Directory(root);
  if (!dir.existsSync()) return const [];
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) => f.path)
      .toList()
    ..sort();
}