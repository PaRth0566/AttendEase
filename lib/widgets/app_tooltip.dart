import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/painting.dart' show positionDependentBox;

import '../screens/web/web_palette.dart';
import '../screens/web/web_rendering.dart';

const _radius = BorderRadius.all(Radius.circular(12));
const _show = Duration(milliseconds: 170);
const _hide = Duration(milliseconds: 120);
const _padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

BoxDecoration glassTooltipDecoration(
  WebPalette palette, {
  bool frosted = false,
}) => BoxDecoration(
  borderRadius: _radius,
  gradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color.lerp(
        palette.raised,
        palette.accent,
        0.06,
      )!.withValues(alpha: frosted ? (palette.dark ? 0.83 : 0.86) : 0.95),
      palette.raised.withValues(
        alpha: frosted ? (palette.dark ? 0.70 : 0.68) : 0.87,
      ),
    ],
  ),
  border: Border.all(
    color: frosted
        ? Colors.white.withValues(alpha: palette.dark ? 0.20 : 0.82)
        : palette.ink.withValues(alpha: 0.16),
  ),
  boxShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: palette.dark ? 0.32 : 0.16),
      blurRadius: 18,
      offset: const Offset(0, 6),
    ),
  ],
);

TextStyle glassTooltipText(WebPalette palette) => TextStyle(
  color: palette.ink,
  fontFamily: 'Inter',
  fontSize: 12,
  fontWeight: FontWeight.w500,
  height: 1.35,
);

/// The shared surface for text hints and interactive chart tooltips.
class GlassTooltipSurface extends StatelessWidget {
  const GlassTooltipSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = WebPalette.of(context);
    if (WebRendering.lightweightOf(context)) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: palette.raised,
          borderRadius: _radius,
          border: Border.all(color: palette.ruleStrong),
        ),
        child: Padding(padding: _padding, child: child),
      );
    }
    final decoration = glassTooltipDecoration(palette, frosted: true);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: _radius,
        boxShadow: decoration.boxShadow,
      ),
      child: ClipRRect(
        borderRadius: _radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          blendMode: BlendMode.src,
          child: DecoratedBox(
            decoration: decoration.copyWith(boxShadow: const []),
            child: Padding(padding: _padding, child: child),
          ),
        ),
      ),
    );
  }
}

Widget _transition(Animation<double> animation, Widget child) => FadeTransition(
  opacity: animation,
  child: ScaleTransition(
    scale: Tween<double>(begin: 0.97, end: 1).animate(animation),
    child: child,
  ),
);

/// Keeps chart tooltips visible during their exit animation and lets them
/// follow the pointer without restarting the entrance on each data point.
class GlassTooltipLayer extends StatelessWidget {
  const GlassTooltipLayer({super.key, required this.tip});

  final Positioned? tip;

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        MediaQuery.disableAnimationsOf(context) ||
        WebRendering.lightweightOf(context);
    return AnimatedSwitcher(
      duration: reducedMotion ? Duration.zero : _show,
      reverseDuration: reducedMotion ? Duration.zero : _hide,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeOut,
      layoutBuilder: (current, previous) =>
          Stack(clipBehavior: Clip.none, children: [...previous, ?current]),
      transitionBuilder: (child, animation) {
        final position = child as Positioned;
        return Positioned(
          left: position.left,
          top: position.top,
          right: position.right,
          bottom: position.bottom,
          width: position.width,
          height: position.height,
          child: _transition(animation, position.child),
        );
      },
      child: tip,
    );
  }
}

/// Material-style hover and touch behavior with a frosted web tooltip.
class AppTooltip extends StatelessWidget {
  const AppTooltip({
    super.key,
    required this.message,
    required this.child,
    this.glass = kIsWeb,
    this.triggerMode,
    this.showDuration,
  });

  final String message;
  final Widget child;
  final bool glass;
  final TooltipTriggerMode? triggerMode;
  final Duration? showDuration;

  @override
  Widget build(BuildContext context) {
    if (!glass) {
      return Tooltip(
        message: message,
        triggerMode: triggerMode,
        showDuration: showDuration,
        child: child,
      );
    }
    if (message.isEmpty || !TooltipVisibility.of(context)) return child;
    final reducedMotion =
        MediaQuery.disableAnimationsOf(context) ||
        WebRendering.lightweightOf(context);
    return RawTooltip(
      semanticsTooltip: message,
      hoverDelay: const Duration(milliseconds: 270),
      touchDelay: showDuration ?? const Duration(milliseconds: 1500),
      triggerMode: triggerMode ?? TooltipTriggerMode.longPress,
      animationStyle: reducedMotion
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: _show,
              reverseDuration: _hide,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeOut,
            ),
      positionDelegate: (position) => positionDependentBox(
        size: position.overlaySize,
        childSize: position.tooltipSize,
        target: position.target,
        verticalOffset: position.targetSize.height / 2 + 6,
        preferBelow: true,
      ),
      tooltipBuilder: (context, animation) => _transition(
        animation,
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 290),
          child: GlassTooltipSurface(
            child: Text(
              message,
              style: glassTooltipText(WebPalette.of(context)),
            ),
          ),
        ),
      ),
      child: child,
    );
  }
}

class AppTooltipIconButton extends IconButton {
  const AppTooltipIconButton({
    super.key,
    required String tooltip,
    required super.onPressed,
    required super.icon,
    super.visualDensity,
    super.padding,
    super.style,
    this.glass = kIsWeb,
  }) : message = tooltip,
       super(tooltip: null);

  final String message;
  final bool glass;

  @override
  Widget build(BuildContext context) =>
      AppTooltip(message: message, glass: glass, child: super.build(context));
}
