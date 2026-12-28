// Days you can skip, under the overall attendance: green glass for a day that
// can be skipped, red for one that cannot, plain for the rest.
import 'package:attend_ease/database/db_helper.dart';
import 'package:attend_ease/screens/dashboard/dashboard_screen.dart';
import 'package:attend_ease/theme/app_colors.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/theme/glass_button.dart';
import 'package:attend_ease/widgets/glass_group.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DBHelper.databaseFileName = 'skip_days_colours_test.db';
  });

  Future<void> wipe() async {
    await DBHelper.resetForTest();
    await databaseFactory.deleteDatabase(
      '${await getDatabasesPath()}/${DBHelper.databaseFileName}',
    );
  }

  tearDownAll(wipe);

  for (final (theme, dark) in [
    (AppTheme.lightTheme, false),
    (AppTheme.darkTheme, true),
  ]) {
    for (final canSkip in [true, false]) {
      testWidgets(
        '${canSkip ? 'green' : 'red'} in the ${dark ? 'dark' : 'light'} theme',
        (tester) async {
          // A lecture on every day but Sunday, always attended or half missed.
          await tester.runAsync(() async {
            await wipe();
            final db = await DBHelper.instance.database;
            final subject = await db.insert('subjects', {
              'name': 'Physics',
              'required_percent': 75.0,
              'semester': 1,
            });
            final now = DateTime.now();
            for (var day = 0; day < 6; day++) {
              final slot = await db.insert('timetable', {
                'day_of_week': day,
                'subject_id': subject,
                'lecture_order': 1,
              });
              for (var week = 2; week < 6; week++) {
                final monday = now.day - now.weekday + 1 - week * 7;
                final date = DateTime(now.year, now.month, monday + day);
                await db.insert('attendance_records', {
                  'timetable_entry_id': slot,
                  'date': DateFormat('yyyy-MM-dd').format(date),
                  'status': canSkip || week.isEven ? 'P' : 'A',
                });
              }
            }
          });
          SharedPreferences.setMockInitialValues({'semester': 1});
          tester.view.physicalSize = const Size(400, 1400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final showcase = ShowcaseView.register();
          addTearDown(showcase.unregister);
          await tester.pumpWidget(
            MaterialApp(theme: theme, home: const DashboardScreen()),
          );
          final heading = find.textContaining('Days you can skip');
          for (var i = 0; i < 200 && heading.evaluate().isEmpty; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }
          await tester.pump(const Duration(seconds: 1));
          expect(heading, findsOneWidget);

          Color fillOf(Finder day) => tester
              .widget<GlassPane>(
                find.descendant(of: day, matching: find.byType(GlassPane)),
              )
              .look
              .fill;
          final AppColors colors = tester.element(heading).appColors;
          final marked = find.bySemanticsLabel(
            RegExp(canSkip ? ', can be skipped' : ', not safe to skip'),
          );
          expect(marked, findsWidgets);
          for (var i = 0; i < marked.evaluate().length; i++) {
            expect(
              fillOf(marked.at(i)),
              canSkip ? colors.successContainer : colors.dangerContainer,
            );
          }
          // Nothing is on offer on a Sunday.
          expect(
            fillOf(find.bySemanticsLabel(RegExp('^Sunday.*, no classes'))),
            GlassButtons.look(theme.brightness, enabled: false).fill,
          );
        },
      );
    }
  }
}
