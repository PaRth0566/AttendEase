import 'package:flutter/material.dart';

import '../theme/glass_nav_theme.dart';

/// An [AppBar] whose buttons answer a touch with their glass alone.
///
/// Its back arrow and actions sit in a `GlassCircle`, which swells under the
/// finger. Flutter's own grey disc would show around that. It is left on where
/// the phone has no such glass, and for the keyboard's focus.
class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassAppBar({
    super.key,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.title,
    this.actions,
    this.flexibleSpace,
    this.elevation,
    this.backgroundColor,
    this.foregroundColor,
    this.iconTheme,
    this.titleSpacing,
    this.toolbarHeight = kToolbarHeight,
  });

  final Widget? leading;
  final bool automaticallyImplyLeading;
  final Widget? title;
  final List<Widget>? actions;
  final Widget? flexibleSpace;
  final double? elevation;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final IconThemeData? iconTheme;
  final double? titleSpacing;
  final double toolbarHeight;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight);

  /// The back arrow [AppBar] would add by itself.
  Widget? _impliedLeading(BuildContext context) {
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (!automaticallyImplyLeading ||
        !(route?.impliesAppBarDismissal ?? false)) {
      return null;
    }
    return route is PageRoute && route.fullscreenDialog
        ? const CloseButton()
        : const BackButton();
  }

  @override
  Widget build(BuildContext context) {
    final bool clear = GlassNavTheme.isClear(context);
    final Widget? leading =
        this.leading ?? (clear ? _impliedLeading(context) : null);
    return AppBar(
      leading: clear && leading != null ? _Bare(child: leading) : leading,
      automaticallyImplyLeading: automaticallyImplyLeading,
      title: title,
      actions: clear
          ? [
              for (final action in actions ?? const <Widget>[])
                _Bare(child: action),
            ]
          : actions,
      flexibleSpace: flexibleSpace,
      elevation: elevation,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      iconTheme: iconTheme,
      titleSpacing: titleSpacing,
      toolbarHeight: toolbarHeight,
    );
  }
}

/// Takes the grey disc off the icon buttons in [child]. It has to be inside the
/// [AppBar], which gives its buttons a disc of its own choosing.
class _Bare extends StatelessWidget {
  const _Bare({required this.child});

  final Widget child;

  static final ButtonStyle _style = ButtonStyle(
    splashFactory: NoSplash.splashFactory,
    overlayColor: WidgetStateProperty.resolveWith(
      (states) =>
          states.contains(WidgetState.pressed) ? Colors.transparent : null,
    ),
  );

  @override
  Widget build(BuildContext context) => IconButtonTheme(
    data: IconButtonThemeData(
      style: _style.merge(IconButtonTheme.of(context).style),
    ),
    child: child,
  );
}
