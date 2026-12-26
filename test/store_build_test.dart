import 'dart:io';

import 'package:attend_ease/router/account_page.dart';
import 'package:attend_ease/router/app_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  test('the app has no developer page unless main_developer.dart adds it', () {
    Iterable<String> paths(List<RouteBase> routes) => routes.expand(
      (route) => [if (route is GoRoute) route.path, ...paths(route.routes)],
    );
    expect(hasDeveloperPage, isFalse);
    final all = paths(AppRouter.router.configuration.routes);
    expect(all, contains('bug-report'));
    expect(all, isNot(contains('developer')));
  });

  test('only main_developer.dart imports the developer page', () {
    final importers = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          if (RegExp(
            r'''^(import|export|part)\b.*(developer_screen|main_developer)\.dart''',
            multiLine: true,
          ).hasMatch(file.readAsStringSync()))
            file.uri.pathSegments.last,
    ];
    expect(importers, everyElement('main_developer.dart'));

    // Nor its library, which only the page itself may use.
    final libraryUsers = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          if (!file.uri.pathSegments.contains('developer') &&
              RegExp(
                r'''^(import|export|part)\b.*/?developer/''',
                multiLine: true,
              ).hasMatch(file.readAsStringSync()))
            file.uri.pathSegments.last,
    ];
    expect(libraryUsers, everyElement('developer_screen.dart'));
  });
}
