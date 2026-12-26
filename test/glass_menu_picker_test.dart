import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/glass_menu_motion.dart';
import 'package:attend_ease/widgets/glass_menu_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int? chosen;

  Future<void> show(
    WidgetTester tester, {
    int count = 3,
    double top = 40,
    bool fillsWidth = true,
    bool still = false,
  }) async {
    chosen = null;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Stack(
              children: [
                Positioned(
                  left: 24,
                  right: 24,
                  top: top,
                  child: GlassMenuPicker<int>(
                    semanticLabel: 'Subject',
                    hint: 'Select subject',
                    fillsWidth: fillsWidth,
                    value: chosen,
                    items: [
                      for (var i = 0; i < count; i++)
                        (value: i, label: 'Subject $i'),
                    ],
                    onChanged: (value) => setState(() => chosen = value),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  final button = find.byType(GlassMenuPicker<int>);

  void phone(WidgetTester tester) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 780);
    addTearDown(tester.view.reset);
  }

  testWidgets('a choice closes the menu and shows on the button', (
    tester,
  ) async {
    phone(tester);
    await show(tester);
    expect(find.text('Select subject'), findsOneWidget);
    expect(find.text('Subject 1'), findsNothing);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Subject 1'));
    await tester.pumpAndSettle();
    expect(chosen, 1);
    expect(find.text('Subject 1'), findsOneWidget);
    expect(find.text('Subject 2'), findsNothing);
    // It can be opened again.
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Subject 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // A finger is down for several frames, and the row under it lights up. That
  // must not be taken for the end of the menu closing.
  testWidgets('a slow tap closes the menu into a button that can be seen', (
    tester,
  ) async {
    phone(tester);
    await show(tester);
    // Finding it cannot tell: the button keeps its place while it is hidden.
    bool seen() => !tester
        .widget<GlassMenuButtonVisibility>(
          find.descendant(
            of: button,
            matching: find.byType(GlassMenuButtonVisibility),
          ),
        )
        .hidden;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(seen(), isFalse);
    final finger = await tester.startGesture(
      tester.getCenter(find.text('Subject 1')),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    // Still on its way back.
    expect(find.text('Subject 2'), findsOneWidget);
    expect(seen(), isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Subject 2'), findsNothing);
    expect(seen(), isTrue);
  });

  testWidgets('a touch outside, or Back, closes it without choosing', (
    tester,
  ) async {
    phone(tester);
    await show(tester);
    for (final close in [
      () => tester.tapAt(const Offset(200, 700)),
      () => tester.binding.handlePopRoute(),
    ]) {
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Subject 2'), findsOneWidget);
      await close();
      await tester.pumpAndSettle();
      expect(find.text('Subject 2'), findsNothing);
      expect(chosen, isNull);
    }
  });

  testWidgets('hold, slide to a row and let go', (tester) async {
    phone(tester);
    await show(tester);
    final finger = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 400));
    await finger.moveBy(const Offset(0, 20));
    await tester.pump(const Duration(milliseconds: 50));
    await finger.moveTo(tester.getCenter(find.text('Subject 2')));
    await tester.pump(const Duration(milliseconds: 50));
    await finger.up();
    await tester.pumpAndSettle();
    expect(chosen, 2);
  });

  testWidgets('holding without sliding leaves it open', (tester) async {
    phone(tester);
    await show(tester);
    await tester.longPress(button);
    await tester.pumpAndSettle();
    expect(chosen, isNull);
    expect(find.text('Subject 2'), findsOneWidget);
  });

  testWidgets('a double tap does not choose the row under the finger', (
    tester,
  ) async {
    phone(tester);
    await show(tester);
    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.tapAt(tester.getCenter(button));
    await tester.pumpAndSettle();
    expect(chosen, isNull);
    expect(find.text('Subject 2'), findsOneWidget);
  });

  testWidgets('a list longer than the screen scrolls, and stays on it', (
    tester,
  ) async {
    phone(tester);
    await show(tester, count: 30, top: 600);
    await tester.tap(button);
    await tester.pumpAndSettle();
    final list = find.byType(SingleChildScrollView);
    final rect = tester.getRect(list);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(780));
    await tester.drag(list, const Offset(0, -2000));
    await tester.pumpAndSettle();
    // Scrolling is not choosing.
    expect(chosen, isNull);
    await tester.tap(find.text('Subject 29'));
    await tester.pumpAndSettle();
    expect(chosen, 29);
  });

  testWidgets('opens upward near the bottom of the screen', (tester) async {
    phone(tester);
    await show(tester, count: 6, top: 700);
    final bottom = tester.getRect(button).bottom;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(SingleChildScrollView)).bottom,
      lessThanOrEqualTo(bottom),
    );
  });

  testWidgets('goes away with the page it belongs to', (tester) async {
    phone(tester);
    final gone = ValueNotifier(false);
    addTearDown(gone.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: gone,
          builder: (context, gone, _) => Scaffold(
            body: gone
                ? const Text('Another page')
                : GlassMenuPicker<int>(
                    semanticLabel: 'Subject',
                    value: null,
                    items: const [(value: 1, label: 'Maths')],
                    onChanged: (_) {},
                  ),
          ),
        ),
      ),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Maths'), findsOneWidget);
    gone.value = true;
    await tester.pumpAndSettle();
    expect(find.text('Maths'), findsNothing);
    final NavigatorState navigator = tester.state(find.byType(Navigator));
    expect(navigator.canPop(), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('works with animations turned off', (tester) async {
    phone(tester);
    await show(tester, still: true, fillsWidth: false);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Subject 2').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Subject 2'));
    await tester.pumpAndSettle();
    expect(chosen, 2);
  });

  testWidgets('a screen reader can open it and choose', (tester) async {
    phone(tester);
    final semantics = tester.ensureSemantics();
    await show(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Subject')),
      matchesSemantics(
        label: 'Subject',
        value: 'Select subject',
        isButton: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Subject'));
    await tester.pumpAndSettle();
    tester.semantics.tap(find.semantics.byLabel('Subject 1'));
    await tester.pumpAndSettle();
    expect(chosen, 1);
    semantics.dispose();
  });

  test('the menu swells past its size, then the button is whole again', () {
    const button = Rect.fromLTWH(70, 20, 150, 52);
    const menu = Rect.fromLTWH(20, 20, 250, 250);
    final motion = GlassMenuMotion(
      button: button,
      pressedButton: button,
      menu: menu,
      menuRadius: 34,
    )..open();
    var widest = 0.0;
    var time = 0.0;
    var peak = 0.0;
    while (!motion.advance(1 / 120)) {
      time += 1 / 120;
      if (motion.drop.width > widest) {
        widest = motion.drop.width;
        peak = time;
      }
      expect(time, lessThan(1.5));
    }
    // The recording it copies peaks at 0.24 s, 2.5% wider than it ends. This one
    // is a little calmer: slower by about a quarter, and gentler as it lands.
    expect(widest / menu.width, inInclusiveRange(1.008, 1.03));
    expect(peak, inInclusiveRange(0.27, 0.34));
    expect(motion.drop.width, closeTo(250, 0.3));

    motion.close();
    time = 0;
    while (!motion.advance(1 / 120)) {
      time += 1 / 120;
      expect(time, lessThan(0.85));
    }
    expect(motion.button, rectMoreOrLessEquals(button));
    expect(motion.plainButton, 1);
  });
}
