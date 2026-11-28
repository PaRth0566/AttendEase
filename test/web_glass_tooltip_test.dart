import 'dart:ui' as ui;

import 'package:attend_ease/widgets/app_tooltip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('glass icon hint fades in on hover and blurs its backdrop', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: AppTooltipIconButton(
              glass: true,
              tooltip: 'New report',
              onPressed: () {},
              icon: const Icon(Icons.upload_file_outlined),
            ),
          ),
        ),
      ),
    );
    final anchor = find.byTooltip('New report');
    expect(anchor, findsOneWidget);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(anchor));
    await tester.pump(const Duration(milliseconds: 269));
    expect(find.byType(GlassTooltipSurface), findsNothing);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('New report'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);

    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(find.byType(GlassTooltipSurface), findsNothing);
  });

  testWidgets('chart tooltip updates its position and fades out on removal', (
    tester,
  ) async {
    Future<void> pumpTip(double? left) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlassTooltipLayer(
            tip: left == null
                ? null
                : Positioned(
                    left: left,
                    top: 12,
                    child: const GlassTooltipSurface(
                      child: Text('82% in this scenario'),
                    ),
                  ),
          ),
        ),
      ),
    );

    await pumpTip(null);
    await pumpTip(20);
    await tester.pumpAndSettle();
    final label = find.text('82% in this scenario');
    expect(tester.getTopLeft(label).dx, 32);

    await pumpTip(48);
    expect(tester.getTopLeft(label).dx, 60);
    await pumpTip(null);
    expect(label, findsOneWidget);
    await tester.pumpAndSettle();
    expect(label, findsNothing);
  });
}
