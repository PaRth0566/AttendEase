import 'package:attend_ease/widgets/lens_switch.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late bool value;
  late List<bool> changes;
  bool accepts = true;

  Widget host({bool slideFirst = false, bool enabled = true}) => MaterialApp(
    home: Center(
      child: StatefulBuilder(
        builder: (context, setState) => LensSwitch(
          value: value,
          slideFirst: slideFirst,
          onChanged: !enabled
              ? null
              : (next) {
                  changes.add(next);
                  if (accepts) setState(() => value = next);
                },
        ),
      ),
    ),
  );

  setUp(() {
    value = false;
    accepts = true;
    changes = [];
  });

  testWidgets('a tap switches it', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.byType(LensSwitch));
    expect(changes, [true]);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(LensSwitch));
    await tester.pumpAndSettle();
    expect(changes, [true, false]);
  });

  testWidgets('a drag reports once, on release', (tester) async {
    await tester.pumpWidget(host());
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(LensSwitch)),
    );
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(changes, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(changes, [true]);
  });

  testWidgets('a drag back to where it began changes nothing', (tester) async {
    await tester.pumpWidget(host());
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(LensSwitch)),
    );
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });

  testWidgets('slideFirst reports once it is across', (tester) async {
    await tester.pumpWidget(host(slideFirst: true));
    await tester.tap(find.byType(LensSwitch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(changes, isEmpty);
    await tester.pumpAndSettle();
    expect(changes, [true]);
  });

  testWidgets('slideFirst: a second tap on the way calls it off', (
    tester,
  ) async {
    await tester.pumpWidget(host(slideFirst: true));
    await tester.tap(find.byType(LensSwitch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byType(LensSwitch));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });

  testWidgets('it settles when a change is turned down', (tester) async {
    accepts = false;
    await tester.pumpWidget(host());
    await tester.drag(find.byType(LensSwitch), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(changes, [true]);
    expect(
      tester.getSemantics(find.byType(LensSwitch)),
      isSemantics(hasToggledState: true, isToggled: false),
    );
  });

  testWidgets('disabled, it ignores touches', (tester) async {
    await tester.pumpWidget(host(enabled: false));
    await tester.tap(find.byType(LensSwitch));
    await tester.drag(find.byType(LensSwitch), const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
  });

  /// Where the thumb rests, as the painter has it.
  Future<void> expectThumb(WidgetTester tester, {required bool on}) async {
    final dynamic painter = tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byType(LensSwitch),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter;
    // ignore: avoid_dynamic_calls
    expect(painter.on, on ? 1 : 0);
  }

  testWidgets('a second tap while it slides turns it round', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.byType(LensSwitch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.byType(LensSwitch));
    await tester.pumpAndSettle();
    expect(changes, [true, false]);
    await expectThumb(tester, on: false);
  });

  testWidgets('it goes back when a slow change fails', (tester) async {
    bool busy = false;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return LensSwitch(
                value: false,
                onChanged: busy ? null : (_) => setState(() => busy = true),
              );
            },
          ),
        ),
      ),
    );
    await tester.drag(find.byType(LensSwitch), const Offset(40, 0));
    await tester.pumpAndSettle();
    await expectThumb(tester, on: true);
    update(() => busy = false);
    await tester.pumpAndSettle();
    await expectThumb(tester, on: false);
  });

  for (final start in [true, false]) {
    testWidgets('the thumb crosses on the very first change, from $start', (
      tester,
    ) async {
      value = start;
      await tester.pumpWidget(host());
      await tester.tap(find.byType(LensSwitch));
      await tester.pumpAndSettle();
      expect(changes, [!start]);
      expectThumb(tester, on: !start);
      await tester.tap(find.byType(LensSwitch));
      await tester.pumpAndSettle();
      expectThumb(tester, on: start);
    });
  }
}
