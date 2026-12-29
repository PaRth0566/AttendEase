import 'dart:io';

import 'package:attend_ease/screens/web/web_calendar_page.dart';
import 'package:attend_ease/screens/web/web_dashboard_page.dart';
import 'package:attend_ease/screens/web/web_insights.dart';
import 'package:attend_ease/screens/web/web_profile_page.dart';
import 'package:attend_ease/screens/web/web_timetable_page.dart';
import 'package:attend_ease/screens/web/web_ui.dart' show kDisplay;
import 'package:attend_ease/services/web_report_store.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'web_local_report_test.dart' show sampleReport;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, file) in [
      ('Inter', 'Inter'),
      (kDisplay, 'PlusJakartaSans'),
    ]) {
      final fonts = FontLoader(family);
      for (final weight in ['Regular', 'SemiBold', 'Bold']) {
        final bytes = File('assets/fonts/$file-$weight.ttf').readAsBytesSync();
        fonts.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await fonts.load();
    }
  });

  testWidgets('report values use the space beside short labels', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const file = 'SVKM_Attendance_Test.pdf';
    final report = WebReport.fromJson({
      ...sampleReport().toJson(),
      'fileName': file,
      'startDate': '2026-09-01',
      'endDate': '2026-12-24',
    });
    await WebReportStore.instance.save(report);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [320.0, 360.0, 768.0, 1920.0]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: WebProfilePage()),
        ),
      );
      await tester.pumpAndSettle();
      for (final value in [file, '1 Sep 2026 – 24 Dec 2026']) {
        expect(
          tester.getSize(find.text(value)).height,
          lessThan(24),
          reason: '$value should fit on one line at $width',
        );
      }
    }
  });

  testWidgets('the timetable switches layouts before splitting a word', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final data = sampleReport().toJson();
    (data['subjects'] as List).first['name'] =
        'Professional Communication and Ethics';
    await WebReportStore.instance.save(WebReport.fromJson(data));
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [768.0, 1440.0]) {
      tester.view.physicalSize = Size(width, 1024);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: WebTimetablePage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Communication'), findsWidgets);
      expect(
        find.text('All days'),
        width == 768 ? findsOneWidget : findsNothing,
      );
      expect(find.text('TIME'), width == 768 ? findsNothing : findsOneWidget);
    }
  });

  testWidgets('selecting a day reuses the painted heatmap', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(body: WebTermHeatmap(report: sampleReport())),
      ),
    );
    final grid = find.byKey(const ValueKey('term-attendance-grid'));
    final before = tester.widget<CustomPaint>(grid).painter!;
    await tester.tapAt(tester.getTopLeft(grid) + const Offset(44, 30));
    await tester.pumpAndSettle();
    final after = tester.widget<CustomPaint>(grid).painter!;
    expect(after, isNot(same(before)));
    expect(after.shouldRepaint(before), isFalse);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  for (final page in const [
    WebDashboardPage(),
    WebCalendarPage(),
    WebTimetablePage(),
    WebProfilePage(),
  ]) {
    for (final width in [320.0, 768.0, 1024.0, 1440.0]) {
      testWidgets('${page.runtimeType} fits $width at double text size', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        await WebReportStore.instance.save(sampleReport());
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: page),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(page.runtimeType), findsOneWidget);
        final scroll = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        for (
          var offset = 600.0;
          offset < scroll.maxScrollExtent + 600;
          offset += 600
        ) {
          scroll.jumpTo(offset.clamp(0, scroll.maxScrollExtent));
          await tester.pump();
        }
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        if (page is WebCalendarPage || page is WebTimetablePage) {
          await tester.tap(
            find.text(page is WebCalendarPage ? 'Register' : 'Edit timetable'),
          );
          await tester.pumpAndSettle();
        }
        if (page is WebTimetablePage) {
          expect(find.text('Save timetable').hitTestable(), findsOneWidget);
          expect(find.text('Cancel').hitTestable(), findsOneWidget);
        }
      });
    }
  }
}
