// The shipped app must not wear Flutter's default dart icon, and the GitHub
// README uses its own dark-tile lockup so it reads in both GitHub themes.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/about_page.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  test('brand masters and platform icons are present', () {
    expect(File('assets/brand/kotobashu-symbol.png').existsSync(), isTrue);
    for (final path in [
      'windows/runner/resources/app_icon.ico',
      'android/app/src/main/res/mipmap-mdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
      'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png',
      'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png',
    ]) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- assets/brand/kotobashu-symbol.png'));
    expect(pubspec, isNot(contains('flutter_launcher_icons')));
  });

  test('the GitHub page uses the dedicated lockup', () {
    final readme = File('../README.md').readAsStringSync();
    expect(readme.startsWith('<div align="center">'), isTrue,
        reason: 'the badge is the very first thing on the GitHub page');
    expect(readme, isNot(contains('# Kotobashu')));
    expect(readme, contains('docs/assets/kotobashu-github.svg'));
    final banner = File('../docs/assets/kotobashu-github.svg').readAsStringSync();
    expect(banner, contains('#161616'));
    expect(banner, contains('#FFFFFF'));
    expect(banner, contains('viewBox="0 0 200 80"'));
    expect(banner, contains('rx="10"'));
    expect(banner, contains('viewBox="49 40 756 169"'));
    expect(banner, contains('width="184"'));
    for (final path in [
      '../docs/assets/kotobashu-symbol-color.svg',
      '../docs/assets/kotobashu-horizontal-color.svg',
      '../docs/BRAND_GUIDELINES.md',
    ]) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
  });

  test('README top links match the section order, with Download and comparison before Languages', () {
    final readme = File('../README.md').readAsStringSync();
    for (final href in [
      '#download',
      '#how-kotobashu-is-different',
      '#features',
      '#languages',
      '#make-it-yours',
      '#technical-details',
    ]) {
      expect(readme, contains(']($href)'), reason: href);
    }
    final headings = RegExp(r'^## .*$', multiLine: true)
        .allMatches(readme)
        .map((m) => m.group(0)!)
        .toList();
    final languages = headings.indexOf('## Languages');
    expect(headings.indexOf('## Download') + 1,
        equals(headings.indexOf('## How Kotobashu is different')));
    expect(headings.indexOf('## How Kotobashu is different') + 1,
        equals(languages));
  });

  test('README media is committed, animated WebP and has no placeholders', () {
    final readme = File('../README.md').readAsStringSync();
    expect(readme.toUpperCase(), isNot(contains('PLACEHOLDER')));
    final refs = RegExp(
      r'docs/assets/media/[a-z0-9.-]+\.webp',
    ).allMatches(readme).map((m) => m.group(0)!).toSet();
    expect(refs, isNotEmpty, reason: 'README must embed real media');
    // The three miniapp showcases sit side by side near the top of the page.
    for (final ref in [
      'docs/assets/media/speak.webp',
      'docs/assets/media/texttutor.webp',
      'docs/assets/media/customdrill.webp',
    ]) {
      expect(refs, contains(ref), reason: 'README must show $ref');
    }
    final showcaseLine = readme.split('\n').firstWhere(
          (line) => line.contains('docs/assets/media/speak.webp'),
        );
    for (final ref in [
      'docs/assets/media/texttutor.webp',
      'docs/assets/media/customdrill.webp',
    ]) {
      expect(showcaseLine, contains(ref), reason: '$ref belongs in the same row');
    }
    // Percentage widths fill the whole README row without wrapping, and the
    // per-miniapp showcase images match the size of the top row.
    expect(RegExp(r'width="33\.3%"').allMatches(showcaseLine).length, equals(3));
    expect(readme, isNot(contains('width="85%"')));
    for (final ref in refs) {
      final bytes = File('../$ref').readAsBytesSync();
      expect(bytes.sublist(0, 4), ascii.encode('RIFF'), reason: ref);
      expect(bytes.sublist(8, 12), ascii.encode('WEBP'), reason: ref);
      expect(bytes.sublist(12, 16), ascii.encode('VP8X'), reason: ref);
      // VP8X flag bit 1 marks an animated image, which autoplays in an <img>.
      expect(bytes[20] & 0x02, isNonZero, reason: '$ref must animate');
    }
  });

  testWidgets('About page shows the tinted one-colour mark', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    await tester.pump();

    final image = tester.widget<Image>(
      find.image(const AssetImage('assets/brand/kotobashu-symbol.png')),
    );
    expect(image.colorBlendMode, BlendMode.srcIn);
    expect(find.text('Kotobashu'), findsOneWidget);
  });
}
