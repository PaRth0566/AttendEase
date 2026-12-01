import 'package:attend_ease/screens/web/web_palette.dart';
import 'package:attend_ease/screens/web/website_theme.dart';
import 'package:attend_ease/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  for (final appTheme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets('website and account palettes in ${appTheme.brightness.name}', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/web/home',
        routes: [
          for (final path in ['/web/home', '/app/profile', '/web/dashboard'])
            GoRoute(
              path: path,
              builder: (_, _) => Scaffold(key: ValueKey(path)),
            ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          theme: appTheme,
          routerConfig: router,
          builder: (_, child) => WebsiteTheme(router: router, child: child!),
        ),
      );

      final palette = WebPalette(appTheme.brightness);
      for (final path in ['/web/home', '/app/profile', '/web/dashboard']) {
        router.go(path);
        await tester.pumpAndSettle();
        final theme = Theme.of(tester.element(find.byKey(ValueKey(path))));
        final isWebsite = path.startsWith('/web/');
        expect(
          theme.scaffoldBackgroundColor,
          isWebsite ? palette.paper : appTheme.scaffoldBackgroundColor,
        );
        expect(
          theme.colorScheme.primary,
          isWebsite ? palette.accent : appTheme.colorScheme.primary,
        );
      }
    });
  }

  test('light and dark popup surfaces are distinct and outlined', () {
    final light = AppTheme.lightTheme;
    final dark = AppTheme.darkTheme;

    expect(
      light.snackBarTheme.backgroundColor,
      isNot(dark.snackBarTheme.backgroundColor),
    );
    expect(
      light.dialogTheme.backgroundColor,
      isNot(dark.dialogTheme.backgroundColor),
    );
    expect(
      light.bottomSheetTheme.backgroundColor,
      isNot(dark.bottomSheetTheme.backgroundColor),
    );

    final lightSnackShape =
        light.snackBarTheme.shape! as RoundedRectangleBorder;
    final darkSnackShape = dark.snackBarTheme.shape! as RoundedRectangleBorder;
    final lightDialogShape = light.dialogTheme.shape! as RoundedRectangleBorder;
    final darkDialogShape = dark.dialogTheme.shape! as RoundedRectangleBorder;

    expect(lightSnackShape.side.style, BorderStyle.solid);
    expect(darkSnackShape.side.style, BorderStyle.solid);
    expect(lightDialogShape.side.style, BorderStyle.solid);
    expect(darkDialogShape.side.style, BorderStyle.solid);
    expect(
      lightSnackShape.side.color,
      isNot(light.snackBarTheme.backgroundColor),
    );
    expect(
      darkSnackShape.side.color,
      isNot(dark.snackBarTheme.backgroundColor),
    );
  });

  test('snackbars use phone insets and a desktop width cap', () {
    final compact = AppTheme.withResponsiveOverlays(
      AppTheme.lightTheme,
      400,
    ).snackBarTheme;
    final wide = AppTheme.withResponsiveOverlays(
      AppTheme.lightTheme,
      1200,
    ).snackBarTheme;

    expect(compact.width, isNull);
    expect(compact.insetPadding, AppTheme.snackBarInsetPadding);
    expect(AppTheme.snackBarInsetPadding.bottom, 4);
    expect(wide.width, AppTheme.snackBarMaxWidth);
  });

  test('popup surfaces do not cast elevation shadows', () {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      expect(theme.snackBarTheme.elevation, 0);
      expect(theme.dialogTheme.elevation, 0);
      expect(theme.bottomSheetTheme.elevation, 0);
      expect(theme.datePickerTheme.elevation, 0);
      expect(theme.popupMenuTheme.elevation, 0);
    }
  });
}
