import 'package:attend_ease/services/attendance_report_sync_service.dart';
import 'package:attend_ease/services/auto_refresh_service.dart';
import 'package:attend_ease/theme/app_colors.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:attend_ease/widgets/dashboard_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets('Both dashboard actions open SAP setup without a login', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final router = GoRouter(
      initialLocation: '/app/dashboard',
      routes: [
        GoRoute(
          path: '/app/dashboard',
          builder: (_, _) => const Scaffold(
            body: Row(children: [AutoFetchButton(), SyncReportButton()]),
          ),
        ),
        GoRoute(
          path: '/app/profile/auto-refresh',
          builder: (_, _) =>
              const Scaffold(body: Text('Auto-Refresh from SAP')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
    );
    await tester.pumpAndSettle();

    for (final button in [
      find.byType(SyncReportButton),
      find.byType(AutoFetchButton),
    ]) {
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Auto-Refresh from SAP'), findsOneWidget);
      expect(router.canPop(), isTrue);
      router.pop();
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
    }
  });

  for (final (outcome, icon) in [
    (FetchOutcome.imported, Icons.check_rounded),
    (FetchOutcome.nothingNew, Icons.check_rounded),
    (FetchOutcome.cooldown, Icons.close_rounded),
    (FetchOutcome.outsideWindow, Icons.close_rounded),
    (FetchOutcome.failed, Icons.close_rounded),
  ]) {
    testWidgets('SAP fetch shows a temporary $outcome icon', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AutoFetchButton(service: _FetchService(outcome)),
          ),
        ),
      );
      final button = find.byType(AutoFetchButton);
      final feedback = find.descendant(of: button, matching: find.byIcon(icon));
      final colors = tester.element(button).appColors;

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Icon>(feedback).color,
        icon == Icons.check_rounded ? colors.success : colors.danger,
      );

      await tester.pump(const Duration(seconds: 1));
      expect(feedback, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(feedback, findsNothing);
      expect(find.byIcon(Icons.cloud_sync_rounded), findsOneWidget);
    });
  }
}

class _FetchService extends AutoRefreshService {
  const _FetchService(this.outcome);

  final FetchOutcome outcome;

  @override
  Future<FetchResult> manualFetch({
    ReportReplaceConfirm? confirmReplace,
  }) async {
    return FetchResult(outcome, 'SAP fetch result');
  }
}
