import 'package:flutter/material.dart';

import 'web_platform.dart';
import 'web_ui.dart';

/// Reloads the current page after a downward pull at the top of a phone
/// viewport. Wrap the navigator so each web page can use its own scroll view.
class WebPullToRefresh extends StatelessWidget {
  const WebPullToRefresh({super.key, required this.child, this.onRefresh});

  final Widget child;
  final RefreshCallback? onRefresh;

  static const _indicatorKey = ValueKey('web-pull-to-refresh');

  static Future<void> _reload() async => reopenWebPage();

  static bool _isPageScroll(ScrollNotification notification) {
    final source = notification.context;
    if (notification.depth != 0 ||
        notification.metrics.axisDirection != AxisDirection.down ||
        source == null) {
      return false;
    }
    // Leave dialogs and existing page-specific refresh actions in control.
    // Asked for every step of a scroll, and it is a long way up the tree.
    return _ours[source] ??=
        ModalRoute.of(source) is PageRoute &&
        source.findAncestorWidgetOfExactType<RefreshIndicator>()?.key ==
            _indicatorKey;
  }

  static final _ours = Expando<bool>();

  @override
  Widget build(BuildContext context) {
    // Crossing the phone breakpoint must not recreate the router subtree.
    final narrow = webNarrow(context);
    final palette = WebPalette.of(context);
    return RefreshIndicator(
      key: _indicatorKey,
      notificationPredicate: narrow ? _isPageScroll : (_) => false,
      onRefresh: onRefresh ?? _reload,
      edgeOffset: MediaQuery.viewPaddingOf(context).top + 60,
      displacement: 24,
      color: palette.accent,
      backgroundColor: palette.raised,
      semanticsLabel: 'Refresh page',
      child: child,
    );
  }
}
