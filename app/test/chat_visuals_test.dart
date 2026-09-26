// Visual-only UI pieces from the Phase 13 polish pass:
//   * CountBadge / BadgedIcon — rail notification badges
//   * the top toast that replaced the bottom full-width SnackBar
// These assert presentation only; no app behaviour is covered here.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/features/chat/app_toast.dart';
import 'package:kotoba/src/features/chat/count_badge.dart';

/// Plain host. Deliberately NOT wrapped in a SizedBox: a tight width from a
/// parent would override the badge's own maxWidth constraint and the sizing
/// assertions would measure the parent, not the badge.
Widget _host({Widget? child}) =>
    MaterialApp(home: Scaffold(body: Center(child: child ?? const SizedBox())));

/// Host whose SCREEN is `w` logical pixels wide (MediaQuery reads the view).
/// Toasts auto-dismiss on a Timer; without draining it the test binding fails
/// with "a Timer is still pending". Pump past the longest default duration.
Future<void> _drainToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
}

Future<void> _screen(WidgetTester tester, double w) async {
  tester.view.physicalSize = Size(w, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host());
}

void main() {
  group('CountBadge', () {
    testWidgets('hugs its number and stays under the max', (tester) async {
      // Relative assertions on purpose: absolute digit widths depend on the
      // test font, but the *relationship* (hug, grow with digits, never exceed
      // the clamp) is the actual contract.
      await tester.pumpWidget(_host(child: const CountBadge(count: 3)));
      final one = tester.getSize(find.byType(CountBadge));
      expect(one.height, closeTo(12.5, 1));
      expect(one.width, lessThan(30), reason: 'a single digit is not the pill');
      expect(find.text('3'), findsOneWidget);

      await tester.pumpWidget(_host(child: const CountBadge(count: 42)));
      final two = tester.getSize(find.byType(CountBadge)).width;
      expect(two, greaterThan(one.width), reason: 'two digits widen it');
      expect(two, lessThanOrEqualTo(23.5));
      expect(find.text('42'), findsOneWidget);
    });

    testWidgets('clamped: 3+ digits abbreviate and never exceed the max width',
        (tester) async {
      await tester.pumpWidget(_host(child: const CountBadge(count: 1234)));
      expect(find.text('99+'), findsOneWidget);
      expect(tester.getSize(find.byType(CountBadge)).width,
          lessThanOrEqualTo(23.5));
    });

    testWidgets('label() is the whole clamping contract', (tester) async {
      expect(CountBadge.label(0), '0');
      expect(CountBadge.label(9), '9');
      expect(CountBadge.label(99), '99');
      expect(CountBadge.label(100), '99+');
      expect(CountBadge.label(99999), '99+');
    });
  });

  group('BadgedIcon', () {
    testWidgets('count 0 renders the icon alone, no empty dot', (tester) async {
      await tester.pumpWidget(_host(
        child: const BadgedIcon(
          count: 0,
          child: Icon(Icons.style_rounded),
        ),
      ));
      expect(find.byType(CountBadge), findsNothing);
      expect(find.byIcon(Icons.style_rounded), findsOneWidget);
    });

    testWidgets('positive count overlays a badge on the icon', (tester) async {
      await tester.pumpWidget(_host(
        child: const BadgedIcon(
          count: 7,
          child: Icon(Icons.style_rounded),
        ),
      ));
      expect(find.byType(CountBadge), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      // Pinned to the icon's top-right corner: it overhangs the right edge and
      // sits above the icon's top.
      final icon = tester.getRect(find.byIcon(Icons.style_rounded));
      final badge = tester.getRect(find.byType(CountBadge));
      expect(badge.right, greaterThan(icon.right));
      expect(badge.top, lessThan(icon.top));
    });
  });

  group('badge centring and size', () {
    testWidgets('digit is centred on BOTH axes inside the badge', (tester) async {
      await tester.pumpWidget(_host(child: const CountBadge(count: 1)));
      final badge = tester.getRect(find.byType(CountBadge));
      final digit = tester.getRect(find.text('1'));
      // Vertical: the earlier line-height trick sat a couple of px low, which is
      // what the user reported as "not centred on the y axis".
      final vCentre = (digit.top + digit.bottom) / 2;
      final bCentre = (badge.top + badge.bottom) / 2;
      expect(vCentre, closeTo(bCentre, 1.5));
      // Horizontal too, even with the min-width box wider than the digit.
      final hCentre = (digit.left + digit.right) / 2;
      final bhCentre = (badge.left + badge.right) / 2;
      expect(hCentre, closeTo(bhCentre, 1.5));
    });

    testWidgets('is a compact badge, well under the original 16px one',
        (tester) async {
      await tester.pumpWidget(_host(child: const CountBadge(count: 5)));
      final size = tester.getSize(find.byType(CountBadge));
      expect(size.height, closeTo(12.5, 1));
      expect(size.height, lessThan(16), reason: 'still smaller than round 1');
      // Text no wider than the badge.
      final text = tester.getSize(find.text('5'));
      expect(text.width, lessThanOrEqualTo(size.width));
    });
  });

  group('top toast', () {
    testWidgets('anchored to the TOP, not the bottom', (tester) async {
      await _screen(tester, 800);
      showAppToast(
          tester.element(find.byType(Scaffold)), 'Added 寿司 to deck');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final toast = tester.getRect(find.text('Added 寿司 to deck'));
      final screen = tester.getSize(find.byType(Scaffold));
      expect(toast.top, lessThan(screen.height / 2),
          reason: 'a toast near the bottom covers the talk button');
      await _drainToast(tester);
    });

    testWidgets('at most half the screen wide', (tester) async {
      await _screen(tester, 800);
      showAppToast(
          tester.element(find.byType(Scaffold)), 'A fairly long notification');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final toast = tester.getRect(find.text('A fairly long notification'));
      expect(toast.width, lessThanOrEqualTo(800 * 0.5 + 1));
      expect(toast.left, greaterThan(0), reason: 'not full-bleed');
      await _drainToast(tester);
    });

    testWidgets('narrow screen: still fits (floor, not a sliver)',
        (tester) async {
      await _screen(tester, 320);
      showAppToast(tester.element(find.byType(Scaffold)), 'Short');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final toast = tester.getRect(find.text('Short'));
      expect(toast.width, lessThanOrEqualTo(320 - 24 + 1));
      expect(toast.width, greaterThan(150));
      await _drainToast(tester);
    });

    testWidgets('very wide screen: capped, not a banner', (tester) async {
      await _screen(tester, 1600);
      showAppToast(tester.element(find.byType(Scaffold)), 'Wide');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final toast = tester.getRect(find.text('Wide'));
      expect(toast.width, lessThanOrEqualTo(421));
      await _drainToast(tester);
    });

    testWidgets('long text wraps to several lines', (tester) async {
      await _screen(tester, 400);
      const msg =
          'This is a deliberately long notification that has to wrap onto more '
          'than a single line so nothing gets cut off for the user to read.';
      showAppToast(tester.element(find.byType(Scaffold)), msg);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final t = tester.widget<Text>(find.text(msg));
      expect(t.maxLines, greaterThanOrEqualTo(4));
      // Wrapped: the rendered toast is taller than a single line's worth.
      final size = tester.getSize(find.byType(Container).last);
      expect(size.height, greaterThan(55), reason: 'wrapped onto >1 line');
      await _drainToast(tester);
    });

    testWidgets('background is OPAQUE: content behind cannot bleed through',
        (tester) async {
      // Regression: a 0.10-alpha fill let the app-bar title and the rail
      // divider show through this top-anchored toast, which the user saw as two
      // stray lines under the text. Painted white-on-white behind it, a
      // translucent toast would show a ghost of that stripe; opaque does not.
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              // A bright marker behind wherever the toast lands.
              Positioned(
                top: 20,
                left: 0,
                right: 0,
                child: Container(height: 6, color: Colors.black),
              ),
              const SizedBox(),
            ],
          ),
        ),
      ));
      showAppToast(tester.element(find.byType(Scaffold)), 'opaque please');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The toast's own fill must be fully solid.
      final containers = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.color != null)
          .toList();
      final fill = containers
          .map((c) => c.color!)
          .firstWhere((c) => c.a >= 0.99 || c.computeLuminance() < 0.99);
      expect(fill.a, anyOf(greaterThanOrEqualTo(0.99), lessThanOrEqualTo(0.01)),
          reason: 'a translucent fill bleeds the layer behind it');
      await _drainToast(tester);
    });

    testWidgets('a second toast replaces the first', (tester) async {
      await _screen(tester, 800);
      showAppToast(tester.element(find.byType(Scaffold)), 'first');
      await tester.pump();
      showAppToast(tester.element(find.byType(Scaffold)), 'second');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('first'), findsNothing);
      expect(find.text('second'), findsOneWidget);
      await _drainToast(tester);
    });

    testWidgets('auto-dismisses after its duration', (tester) async {
      await _screen(tester, 800);
      showAppToast(tester.element(find.byType(Scaffold)), 'gone soon',
          duration: const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('gone soon'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('gone soon'), findsNothing);
    });
  });
}
