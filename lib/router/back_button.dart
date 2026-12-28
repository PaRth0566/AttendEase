import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Android's back button.
///
/// The three tabs are drawn by `RootScreen` itself, so the navigators go_router
/// sets up for them are never built. Its own handling looks for one on every
/// press and failed, and Android then closed the app: with a dialog open over a
/// tab, Back left AttendEase instead of closing the dialog.
///
/// Everything Back can close in the app, pages, dialogs, sheets and menus alike,
/// is on the root navigator, so asking that is enough. When it has nothing to
/// close either, the press goes to Android, which leaves the app.
class AppBackButtonDispatcher extends RootBackButtonDispatcher {
  AppBackButtonDispatcher(this._navigator);

  final GlobalKey<NavigatorState> _navigator;

  @override
  Future<bool> didPopRoute() async {
    final NavigatorState? navigator = _navigator.currentState;
    // The website keeps go_router's way: its tabs are built by go_router.
    if (kIsWeb || navigator == null) return super.didPopRoute();
    return navigator.maybePop();
  }
}

/// [router] as `MaterialApp.router` takes it, with [AppBackButtonDispatcher].
/// Keep the result: a new one on every build would start the router over.
RouterConfig<RouteMatchList> withAppBackButton(
  GoRouter router,
  GlobalKey<NavigatorState> navigator,
) => RouterConfig<RouteMatchList>(
  routeInformationProvider: router.routeInformationProvider,
  routeInformationParser: router.routeInformationParser,
  routerDelegate: router.routerDelegate,
  backButtonDispatcher: AppBackButtonDispatcher(navigator),
);
