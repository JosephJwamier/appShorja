import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/widgets/system_nav_inset.dart';

const _button = Key('last-button');

/// A form whose last button sits at the very bottom of its page, like
/// «رفع المنتج» on add-item.
Widget _app({Widget? home}) => MaterialApp(
      navigatorObservers: [SystemNavInset.observer],
      builder: (context, child) => SystemNavInset(child: child!),
      home: home ??
          const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(key: _button, height: 50, width: 200),
            ),
          ),
    );

void main() {
  // 3x screen, 800 logical points tall; the system's back/home/recents bar
  // takes the bottom 48.
  void navBar(WidgetTester tester, {double bottom = 48, double keyboard = 0}) {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.viewPadding = FakeViewPadding(bottom: bottom * 3);
    // The engine takes the keyboard out of the padding (it covers the bar).
    final visible = (bottom - keyboard).clamp(0.0, bottom).toDouble();
    tester.view.padding = FakeViewPadding(bottom: visible * 3);
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 3);
    addTearDown(tester.view.reset);
  }

  testWidgets('the last button stays above the system nav bar', (tester) async {
    navBar(tester);
    await tester.pumpWidget(_app());
    expect(tester.getBottomLeft(find.byKey(_button)).dy, 800 - 48);
  });

  testWidgets('pages below are not padded a second time', (tester) async {
    navBar(tester);
    late double seen;
    await tester.pumpWidget(_app(
      home: Scaffold(
        body: Builder(builder: (context) {
          seen = MediaQuery.paddingOf(context).bottom;
          return const SafeArea(child: SizedBox.expand(key: _button));
        }),
      ),
    ));
    expect(seen, 0);
    expect(tester.getBottomLeft(find.byKey(_button)).dy, 800 - 48);
  });

  testWidgets('with the keyboard open nothing is added above it', (tester) async {
    navBar(tester, keyboard: 300);
    await tester.pumpWidget(_app());
    expect(tester.getBottomLeft(find.byKey(_button)).dy, 800 - 300);
  });

  testWidgets('the strip takes the colour of the screen on top', (tester) async {
    navBar(tester);
    await tester.pumpWidget(_app(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const NavStripColor(
                  child: Scaffold(backgroundColor: Colors.black),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(SystemNavInset.color.value, SystemNavInset.defaultColor);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(SystemNavInset.color.value, Colors.black);

    // A light sheet over the dark screen lies on the strip: its colour wins.
    showModalBottomSheet<void>(
      context: tester.element(find.byType(NavStripColor)),
      builder: (_) => const SizedBox(key: Key('sheet'), height: 100),
    );
    await tester.pumpAndSettle();
    expect(SystemNavInset.color.value, SystemNavInset.defaultColor);

    Navigator.pop(tester.element(find.byKey(const Key('sheet'))));
    await tester.pumpAndSettle();
    expect(SystemNavInset.color.value, Colors.black);

    Navigator.pop(tester.element(find.byType(NavStripColor)));
    await tester.pumpAndSettle();
    expect(SystemNavInset.color.value, SystemNavInset.defaultColor);
  });
}
