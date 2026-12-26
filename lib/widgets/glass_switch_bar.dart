import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import '../theme/app_motion.dart';
import '../theme/glass_button.dart';
import '../theme/glass_nav_theme.dart';
import 'clear_glass.dart';
import 'jelly.dart';

/// One choice of a [GlassSwitchBar]. A screen reader says [name] in place of a
/// shortened [label].
typedef GlassSwitchItem = ({String label, String? name, IconData? icon});

/// A row of choices as one bar, made like the nav bar: a capsule of the same
/// glass, and a pill that lifts, stretches across to the choice and wobbles as
/// it lands.
///
/// Phones whose nav bar is not [ClearGlass] get a painted bar with a pill that
/// slides.
class GlassSwitchBar extends StatelessWidget {
  const GlassSwitchBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onChanged,
  });

  final List<GlassSwitchItem> items;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  /// Between the capsule and the pill.
  static const double _padding = 4;

  bool get _hasIcons => items.any((item) => item.icon != null);
  double get _height => _hasIcons ? 58 : 50;
  double get _labelSize => _hasIcons ? 11.5 : 14;
  static const double _iconSize = 22;

  /// Room around the bar to swell, and for the lifted pill and the shadows. The
  /// glass is cut off at the edge of what it is given.
  static const double _room = 40;

  void _select(int index) {
    if (index != selectedIndex) onChanged(index);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _height,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        if (GlassNavTheme.isClear(context))
          Positioned.fill(
            left: -_room,
            top: -_room,
            right: -_room,
            bottom: -_room,
            child: ExcludeSemantics(
              child: LayoutBuilder(
                builder: (context, box) =>
                    _clearBar(context, box.maxWidth - _room * 2),
              ),
            ),
          )
        else
          Positioned.fill(child: ExcludeSemantics(child: _paintedBar(context))),
        // The glass bar reads raw touches, which a screen reader cannot send.
        Positioned.fill(
          child: Row(
            children: [
              for (final (index, item) in items.indexed)
                Expanded(
                  child: Semantics(
                    container: true,
                    button: true,
                    selected: index == selectedIndex,
                    label: item.name ?? item.label,
                    onTap: () => _select(index),
                    child: const SizedBox.expand(),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _clearBar(BuildContext context, double width) {
    final Brightness brightness = Theme.of(context).brightness;
    Widget bar(ValueNotifier<double>? position) => MediaQuery.removePadding(
      // The bar would keep clear of the system's own.
      context: context,
      removeBottom: true,
      child: LiquidGlassTabBar(
        selectedIndex: selectedIndex,
        positionSource: position,
        onChanged: _select,
        haptics: false,
        width: width,
        height: _height,
        margin: const EdgeInsets.only(bottom: _room),
        itemPadding: _padding,
        capsule: CustomPaint(
          painter: GlassButtons.shadow(brightness),
          // Nothing behind it needs softening.
          child: const ClearGlass(softens: false, child: SizedBox.expand()),
        ),
        pillStyle: LiquidGlassTabPillStyle(
          color: GlassNavTheme.selectionTint(brightness),
          // The words are closer together than in the nav bar, so its edge is
          // often on one. Much more than this and they break into colours.
          dispersion: 0.2,
        ),
        itemStyle: LiquidGlassTabItemStyle(
          selectedColor: GlassNavTheme.selectedIcon(brightness),
          unselectedColor: GlassNavTheme.unselectedContent(brightness),
          iconSize: _hasIcons ? _iconSize : 0,
          underGlassIconSize: _hasIcons ? _iconSize : 0,
          iconLabelGap: _hasIcons ? 2 : 0,
          labelFontSize: _labelSize,
          underGlassLabelFontSize: _labelSize,
        ),
        items: [
          for (final item in items)
            LiquidGlassTabBarItem(
              label: item.label,
              icon: item.icon,
              iconBuilder: item.icon == null
                  ? (_, _) => const SizedBox.shrink()
                  : null,
              labelBuilder: (_, label) => _fit(
                width / items.length - _padding * 2,
                Text(item.label, maxLines: 1, style: label.textStyle),
              ),
            ),
        ],
      ),
    );
    // The nav bar's own touch selects as the finger lands. Where the page
    // scrolls, that would change a setting every time a scroll began here.
    return Scrollable.maybeOf(context, axis: Axis.vertical) == null
        ? bar(null)
        : _ScrollSafe(
            count: items.length,
            selectedIndex: selectedIndex,
            inset: _room,
            onChanged: _select,
            builder: bar,
          );
  }

  /// Large text, or a long word on a narrow phone, shrinks to fit.
  static Widget _fit(double width, Widget label) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: math.max(0, width)),
    child: FittedBox(fit: BoxFit.scaleDown, child: label),
  );

  Widget _paintedBar(BuildContext context) {
    final Brightness brightness = Theme.of(context).brightness;
    return CustomPaint(
      painter: GlassButtons.shadow(brightness),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: GlassButtons.fill(brightness),
          shape: StadiumBorder(
            side: BorderSide(color: GlassButtons.edge(brightness)),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(_padding),
          child: Stack(
            children: [
              AnimatedAlign(
                duration: AppMotion.duration(context, AppMotion.emphasized),
                curve: Curves.easeOutBack,
                alignment: Alignment(
                  items.length < 2
                      ? 0
                      : selectedIndex * 2 / (items.length - 1) - 1,
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: 1 / items.length,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: GlassNavTheme.selectionTint(brightness),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (index, item) in items.indexed)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _select(index),
                        child: _paintedItem(
                          item,
                          index == selectedIndex
                              ? GlassNavTheme.selectedLabel(brightness)
                              : GlassNavTheme.unselectedContent(brightness),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _paintedItem(GlassSwitchItem item, Color ink) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 2,
      children: [
        if (item.icon != null) Icon(item.icon, size: _iconSize, color: ink),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              item.label,
              maxLines: 1,
              style: TextStyle(
                fontSize: _labelSize,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// Works a glass bar by taps and sideways drags, and leaves up and down to the
/// page.
class _ScrollSafe extends StatefulWidget {
  const _ScrollSafe({
    required this.count,
    required this.selectedIndex,
    required this.inset,
    required this.onChanged,
    required this.builder,
  });

  final int count;
  final int selectedIndex;

  /// Space around the bar.
  final double inset;
  final ValueChanged<int> onChanged;

  /// Builds the bar, whose pill follows the position it is given.
  final Widget Function(ValueNotifier<double> position) builder;

  @override
  State<_ScrollSafe> createState() => _ScrollSafeState();
}

class _ScrollSafeState extends State<_ScrollSafe>
    with SingleTickerProviderStateMixin {
  late final ValueNotifier<double> _position = ValueNotifier(
    widget.selectedIndex.toDouble(),
  );

  /// Takes the pill from where the finger left it to the nearest choice.
  late final AnimationController _landing;

  double _from = 0;
  double _startX = 0;

  int get _last => widget.count - 1;
  double get _step => (context.size!.width - widget.inset * 2) / widget.count;

  // Not when it is first used: for a bar never dragged that is in [dispose],
  // which is too late to make one.
  @override
  void initState() {
    super.initState();
    _landing = AnimationController.unbounded(vsync: this, value: 0)
      ..addListener(() => _position.value = _landing.value);
  }

  @override
  void didUpdateWidget(_ScrollSafe oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Chosen from outside. The pill goes there by itself.
    if (widget.selectedIndex != oldWidget.selectedIndex &&
        !_landing.isAnimating) {
      _position.value = widget.selectedIndex.toDouble();
    }
  }

  @override
  void dispose() {
    _landing.dispose();
    _position.dispose();
    super.dispose();
  }

  void _tap(TapUpDetails details) {
    _landing.stop();
    final int index = ((details.localPosition.dx - widget.inset) / _step)
        .floor()
        .clamp(0, _last);
    _position.value = index.toDouble();
    widget.onChanged(index);
  }

  void _grab(DragStartDetails details) {
    _landing.stop();
    _from = _position.value;
    _startX = details.localPosition.dx;
  }

  void _drag(DragUpdateDetails details) {
    _position.value = (_from + (details.localPosition.dx - _startX) / _step)
        .clamp(0.0, _last.toDouble());
  }

  void _drop() {
    final int index = _position.value.round();
    _landing.value = _position.value;
    _landing.animateTo(
      index.toDouble(),
      duration: AppMotion.duration(context, AppMotion.fast),
      curve: Curves.easeOut,
    );
    widget.onChanged(index);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapUp: _tap,
    onHorizontalDragStart: _grab,
    onHorizontalDragUpdate: _drag,
    onHorizontalDragEnd: (_) => _drop(),
    // The bar gives under the finger as a button does.
    child: Jelly(child: IgnorePointer(child: widget.builder(_position))),
  );
}
