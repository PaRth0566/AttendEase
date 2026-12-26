import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/liquid_tab_bar.dart';

const List<LiquidTab> _days = [
  (label: 'Mon', name: 'Monday'),
  (label: 'Tue', name: 'Tuesday'),
  (label: 'Wed', name: 'Wednesday'),
  (label: 'Thu', name: 'Thursday'),
  (label: 'Fri', name: 'Friday'),
  (label: 'Sat', name: 'Saturday'),
];

void main() {
  late List<int> chosen;

  Future<void> pump(
    WidgetTester tester, {
    double width = 328,
    double textScale = 1,
    bool still = false,
  }) {
    chosen = [];
    int selected = 0;
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: still,
          ),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: StatefulBuilder(
                  builder: (context, setState) => LiquidTabBar(
                    tabs: _days,
                    selectedIndex: selected,
                    onChanged: (index) {
                      chosen.add(index);
                      setState(() => selected = index);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Offset day(WidgetTester tester, String name) =>
      tester.getCenter(find.bySemanticsLabel(name));

  testWidgets('a tap chooses a day once, and the pill comes to rest', (
    tester,
  ) async {
    await pump(tester);
    await tester.tapAt(day(tester, 'Thursday'));
    await tester.pumpAndSettle();
    await tester.tapAt(day(tester, 'Thursday'));
    await tester.pumpAndSettle();
    expect(chosen, [3]);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Thursday')),
      isSemantics(isSelected: true, isButton: true, hasTapAction: true),
    );
  });

  testWidgets('a drag chooses only the day it is let go on', (tester) async {
    await pump(tester);
    final finger = await tester.startGesture(day(tester, 'Monday'));
    for (final name in ['Tuesday', 'Wednesday', 'Friday']) {
      await finger.moveTo(day(tester, name));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(chosen, isEmpty);
    await finger.up();
    await tester.pumpAndSettle();
    expect(chosen, [4]);
  });

  testWidgets('without animations the pill is there at once', (tester) async {
    await pump(tester, still: true);
    await tester.tapAt(day(tester, 'Saturday'));
    await tester.pump();
    expect(chosen, [5]);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('every day fits and can be tapped, at any size', (tester) async {
    for (final double width in [280, 328, 380, 520]) {
      for (final double scale in [1, 2]) {
        await pump(tester, width: width, textScale: scale);
        await tester.pump();
        final Rect bar = tester.getRect(find.byType(LiquidTabBar));
        expect(bar.height, greaterThanOrEqualTo(48));
        double edge = bar.left;
        for (final tab in _days) {
          final Rect slot = tester.getRect(find.bySemanticsLabel(tab.name));
          expect(slot.left, greaterThanOrEqualTo(edge));
          expect(slot.width, greaterThan(40));
          edge = slot.right - 0.01;
        }
        expect(edge, lessThanOrEqualTo(bar.right));
      }
    }
  });

  testWidgets('scrolling the page over the row chooses nothing', (
    tester,
  ) async {
    await pump(tester);
    final finger = await tester.startGesture(day(tester, 'Friday'));
    await tester.pump(const Duration(milliseconds: 50));
    await finger.moveBy(const Offset(2, 60));
    await tester.pump(const Duration(milliseconds: 50));
    await finger.up();
    await tester.pumpAndSettle();
    expect(chosen, isEmpty);
  });

  testWidgets('pulled past an end it chooses the last day', (tester) async {
    await pump(tester);
    final finger = await tester.startGesture(day(tester, 'Thursday'));
    for (int i = 0; i < 8; i++) {
      await finger.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(chosen, [5]);
  });

  testWidgets('a second finger does not take the pill over', (tester) async {
    await pump(tester);
    final first = await tester.startGesture(day(tester, 'Tuesday'));
    final second = await tester.startGesture(
      day(tester, 'Saturday'),
      pointer: 99,
    );
    await tester.pump(const Duration(milliseconds: 50));
    await second.up();
    expect(chosen, isEmpty);
    await first.up();
    await tester.pumpAndSettle();
    expect(chosen, [1]);
  });
}
