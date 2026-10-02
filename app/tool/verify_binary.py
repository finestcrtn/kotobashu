#!/usr/bin/env python3
"""Does the release binary actually contain the source's current code?

The technique this replaces was:

    strings -a build/linux/x64/release/bundle/lib/libapp.so | grep -cF "<string>"

and it reports **false negatives** for any log message containing a character
outside Latin-1. Dart stores a string literal as a one-byte string when every
character fits in a byte, and as a two-byte string as soon as one does not -- so
"has no alphabet — lookup inert" is written with a null between every character
and `grep -F "no alphabet"` cannot find it. A clean build would then be reported
as a stale one, which is a wild goose chase: the trap of this project is stale
caches, so the failure mode sends you straight at the one thing that is not
broken.

So search both encodings, and exit non-zero when neither has the string.
"""
import sys
import os
import glob

binary = 'build/linux/x64/release/bundle/lib/libapp.so'


def find(data, needle: str):
    """Where the needle is stored, if anywhere. Both widths, both endiannesses."""
    for label, enc in (('ascii', 'ascii'), ('utf16le', 'utf-16-le'),
                       ('utf16be', 'utf-16-be')):
        try:
            blob = needle.encode(enc)
        except UnicodeEncodeError:
            continue
        at = data.find(blob)
        if at >= 0:
            return label, at
    return None, -1


def main(argv):
    if not os.path.exists(binary):
        print('FAIL  no binary at %s — build first' % binary)
        return 2
    data = open(binary, 'rb').read()

    stale = [f for f in glob.glob('lib/**/*.dart', recursive=True)
             if os.path.getmtime(f) > os.path.getmtime(binary)]
    if stale:
        print('FAIL  binary is older than %d lib/ file(s), e.g. %s'
              % (len(stale), stale[0]))
        return 2
    print('ok    binary is newer than all %d lib/ files'
          % len(glob.glob('lib/**/*.dart', recursive=True)))

    # Strings that must be present for the per-pair dictionary work to exist.
    required = [
        'rebuilt alphabet for',       # the legacy-database repair
        'no dictionary for pair',     # a pair with no dictionary is inert
        'has no alphabet',            # refuses to claim readiness without one
        '_wordSpans',                 # phrase lookup inside a sentence
        'hasAlphabet',
        'hasDelimitedWords',         # the dictionary says if words are delimited
        'no resolver yet',           # refuses to guess a pack
        '_inflectionsOf',             # inflection is universal, not per-language
        'findFuzzy',                  # near matching exists and is threshold-driven
        'contractionForms',           # contractions are not suffixes
        'parsePlainEntry',            # plain-text entries are laid out, not dumped
        'planDictionary',             # a custom pair's dictionary is resolved, not assumed
        'CustomPairOutcome',           # creation says what actually happened
        'lookupFuzzyThreshold',       # the threshold is persisted, not hardcoded
    ]
    # Strings that must be GONE, each one a language-specific branch we deleted.
    forbidden = [
        'isJapanese',                 # the last place the engine knew its language
        '_wordStartAt',               # narrowing the scan instead of skipping it
        'productiveSuffixes',         # a gate that read 11% on a real dictionary
    ]

    bad = 0
    for s in required:
        where, at = find(data, s)
        if where:
            print('ok    %-26s %s @%d' % ('"%s"' % s[:26], where, at))
        else:
            print('FAIL  missing: %r' % s)
            bad += 1
    for s in forbidden:
        where, at = find(data, s)
        if where == 'ascii':
            print('FAIL  still present: %r — a language branch is back' % s)
            bad += 1
        else:
            print('ok    %-26s absent (%s)' % ('"%s"' % s[:26],
                                               where or 'not found'))

    print('\n%s' % ('FAIL  %d problem(s)' % bad if bad else
                    'binary matches the source'))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
