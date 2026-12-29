import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../../widgets/app_tooltip.dart';
import 'web_palette.dart';

/// Applies the website palette to the active route and its Navigator overlays.
class WebsiteTheme extends StatefulWidget {
  const WebsiteTheme({super.key, required this.router, required this.child});

  final GoRouter router;
  final Widget child;

  @override
  State<WebsiteTheme> createState() => _WebsiteThemeState();
}

class _WebsiteThemeState extends State<WebsiteTheme> {
  late bool _website = _usesWebsitePalette;

  bool get _usesWebsitePalette {
    final path = widget.router.routerDelegate.currentConfiguration.uri.path;
    return path == '/web' || path.startsWith('/web/');
  }

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_routeChanged);
  }

  @override
  void didUpdateWidget(WebsiteTheme oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router == widget.router) return;
    oldWidget.router.routerDelegate.removeListener(_routeChanged);
    widget.router.routerDelegate.addListener(_routeChanged);
    _website = _usesWebsitePalette;
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_routeChanged);
    super.dispose();
  }

  void _routeChanged() {
    final website = _usesWebsitePalette;
    if (website == _website) return;
    final scheduler = SchedulerBinding.instance;
    // The Router can resolve its initial location synchronously while building.
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      scheduler.addPostFrameCallback((_) {
        if (mounted) _routeChanged();
      });
      return;
    }
    setState(() => _website = website);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Everything changes in one frame. Easing the colours here redrew every
    // page in full a dozen times, and what goes by brightness had already
    // jumped. The browser animates the change instead: see [ThemeCrossfade].
    return Theme(
      data: _withStillButtons(
        _website ? _websitePalette(theme, WebPalette(theme.brightness)) : theme,
      ),
      child: widget.child,
    );
  }

  /// A button eases to new colours by blending two whole themes on every frame,
  /// each button for itself: slow, and pale buttons on a page already dark.
  ThemeData _withStillButtons(ThemeData theme) {
    ButtonStyle still(ButtonStyle? style) => (style ?? const ButtonStyle())
        .copyWith(animationDuration: Duration.zero);
    return theme.copyWith(
      textButtonTheme: TextButtonThemeData(
        style: still(theme.textButtonTheme.style),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: still(theme.iconButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: still(theme.outlinedButtonTheme.style),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: still(theme.filledButtonTheme.style),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: still(theme.elevatedButtonTheme.style),
      ),
    );
  }

  ThemeData _websitePalette(ThemeData theme, WebPalette palette) {
    // Material paints these on menus and pickers, which are solid.
    final soft = Color.alphaBlend(palette.accentSoft, palette.raised);
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        primary: palette.accent,
        onPrimary: palette.onAccent,
        secondary: palette.accent,
        onSecondary: palette.onAccent,
        primaryContainer: soft,
        onPrimaryContainer: palette.accent,
        secondaryContainer: soft,
        onSecondaryContainer: palette.accent,
        surface: palette.raised,
        onSurface: palette.ink,
        onSurfaceVariant: palette.muted,
        surfaceContainerHighest: Color.alphaBlend(
          palette.sunken,
          palette.raised,
        ),
        outline: palette.ruleStrong,
        outlineVariant: palette.rule,
        error: palette.bad,
      ),
      scaffoldBackgroundColor: palette.paper,
      cardColor: palette.raised,
      tooltipTheme: TooltipThemeData(
        decoration: glassTooltipDecoration(palette),
        textStyle: glassTooltipText(palette),
      ),
      dividerColor: palette.rule,
      extensions: [...theme.extensions.values, palette],
    );
  }
}
