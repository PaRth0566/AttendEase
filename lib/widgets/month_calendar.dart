import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/haptics.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimens.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../theme/glass_button.dart';
import '../theme/glass_surface.dart';
import 'jelly.dart';
import 'month_wheel.dart';
import 'rolling_title.dart';
import 'slider_motion.dart';

/// What the attendance on a day came to.
enum DayMark {
  present('All present', 'Present'),
  absent('All absent', 'Absent'),
  mixed('Mixed', 'Mixed'),
  off('No classes', 'No class');

  const DayMark(this.label, this.short);

  final String label;

  /// For the legend.
  final String short;

  Color color(AppColors colors, Brightness brightness) => switch (this) {
    present => colors.success,
    absent => colors.danger,
    mixed => colors.warning,
    off =>
      brightness == Brightness.dark ? Colors.white.withAlpha(100) : Colors.grey,
  };
}

/// What a day is drawn on.
enum DayShape {
  /// A rounded square with a coloured edge.
  square,

  /// A disc without one.
  round;

  BoxDecoration _plate(
    BuildContext context,
    DayMark? mark, {
    required double size,
    bool edged = true,
  }) {
    final Brightness brightness = Theme.of(context).brightness;
    final bool dark = brightness == Brightness.dark;
    final Color? color = mark?.color(context.appColors, brightness);
    if (this == round) {
      return BoxDecoration(
        shape: BoxShape.circle,
        color: mark == DayMark.off
            ? Colors.transparent
            : color?.withValues(alpha: dark ? 0.3 : 0.2) ?? Colors.transparent,
      );
    }
    final bool lit = color != null && mark != DayMark.off;
    return BoxDecoration(
      borderRadius: _corners(size),
      color: switch (mark) {
        null => Colors.transparent,
        DayMark.off => dark ? const Color(0x0FFFFFFF) : const Color(0x0D1B2333),
        _ => color!.withValues(alpha: dark ? 0.2 : 0.16),
      },
      border: Border.all(
        color: lit && edged
            ? color.withValues(alpha: dark ? 0.6 : 0.48)
            : Colors.transparent,
        width: 1.2,
      ),
    );
  }

  static BorderRadius _corners(double size) =>
      BorderRadius.circular(size * 0.27);
}

/// How a day of several is picked. See [MonthCalendar.pickOf].
enum DayPick {
  /// Tapped, or at either end of a range.
  picked,

  /// Inside a range.
  between,
}

/// What the colours of a [MonthCalendar] mean, in a bar for the foot of its
/// card. The keys are the days in small.
class CalendarLegend extends StatelessWidget {
  const CalendarLegend({super.key, this.shape = DayShape.square});

  final DayShape shape;

  /// From the bar to the edge of the card.
  static const double margin = 14;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(margin, 2, margin, margin),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
      decoration: BoxDecoration(
        color: Glass.sunken(theme.brightness),
        borderRadius: AppDimens.brLg,
      ),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: LayoutBuilder(
          // Spread over the bar, and all smaller together where they do not fit.
          builder: (context, box) => FittedBox(
            fit: BoxFit.scaleDown,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: box.maxWidth),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final mark in DayMark.values) _key(context, mark),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _key(BuildContext context, DayMark mark) {
    final ThemeData theme = Theme.of(context);
    const double size = 15;
    // A day off is too faint to be told from the bar at this size.
    final BoxDecoration plate = mark == DayMark.off
        ? shape
              ._plate(context, null, size: size)
              .copyWith(
                color: theme.textTheme.bodyLarge?.color?.withValues(alpha: 0.2),
              )
        : shape._plate(context, mark, size: size);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 7,
        children: [
          SizedBox.square(
            dimension: size,
            child: DecoratedBox(decoration: plate),
          ),
          Text(
            mark.short,
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.bodySmall!.copyWith(
              fontSize: 12.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
              color: theme.textTheme.bodyLarge?.color?.withValues(alpha: 0.78),
            ),
          ),
        ],
      ),
    );
  }
}

/// A month of days, for a card to hold.
///
/// The arrows and a swipe slide to the next month, and the height follows the
/// number of weeks in it. The month's name rolls over letter by letter. Tap the
/// name, and the days make way for a wheel to pick a month on.
class MonthCalendar extends StatefulWidget {
  const MonthCalendar({
    super.key,
    required this.firstDay,
    required this.lastDay,
    required this.month,
    required this.onMonthChanged,
    required this.selectedDay,
    required this.onDaySelected,
    this.markOf,
    this.pickOf,
    this.shape = DayShape.square,
    this.swipes = true,
  });

  /// The days that can be picked. With [firstDay] after [lastDay] there are
  /// none, and the month of [lastDay] is all there is to see.
  final DateTime firstDay;
  final DateTime lastDay;

  /// Any day of the month on show.
  final DateTime month;

  /// Called with the first day of the month.
  final ValueChanged<DateTime> onMonthChanged;

  final DateTime? selectedDay;

  /// Not called for the day that is already selected.
  final ValueChanged<DateTime> onDaySelected;

  /// Asked only for days that can be picked.
  ///
  /// Without it the days have no colours, and the selected one is filled with
  /// blue, since there is no colour under it to keep in sight.
  final DayMark? Function(DateTime day)? markOf;

  /// For picking several days or a range, in place of [selectedDay].
  final DayPick? Function(DateTime day)? pickOf;
  final DayShape shape;

  /// Whether a swipe over the days turns the month. Where it does not, the swipe
  /// is left to whatever the calendar lies on.
  final bool swipes;

  @override
  State<MonthCalendar> createState() => _MonthCalendarState();
}

/// Months are counted from year 0, so that they can be slid through.
int _indexOf(DateTime day) => day.year * 12 + day.month - 1;

DateTime _monthAt(int index) => DateTime.utc(index ~/ 12, index % 12 + 1);

/// Empty places before the 1st, in weeks that start on a Sunday.
int _blanksOf(int month) => _monthAt(month).weekday % 7;

int _daysOf(int month) => DateTime.utc(month ~/ 12, month % 12 + 2, 0).day;

int _weeksOf(int month) => ((_blanksOf(month) + _daysOf(month)) / 7).ceil();

class _MonthCalendarState extends State<MonthCalendar>
    with TickerProviderStateMixin {
  /// No bounce, and at rest after about a quarter of a second.
  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 484,
  );

  static const double _side = 14;
  static const _inset = EdgeInsets.symmetric(horizontal: _side);
  static const double _headerHeight = 52;
  static const double _weekdaysHeight = 28;

  /// A swipe faster than this, in points a second, turns the month however
  /// short it was.
  static const double _flick = 320;

  /// The month on show, as an [_indexOf]. Between two while it slides.
  late final _at = SliderSpring(
    this,
    _spring,
    _month.toDouble(),
    tolerance: 0.0008,
  );

  /// 0 for the days, 1 for the wheel.
  late final _open = SliderSpring(this, _spring, 0);
  late final Listenable _motion = Listenable.merge([_at, _open]);

  late int _month = _indexOf(widget.month);
  bool _picking = false;

  /// Where a swipe has got to, before it is held back at either end.
  double _pulled = 0;

  int get _last => _indexOf(widget.lastDay);
  int get _first => math.min(_indexOf(widget.firstDay), _last);

  @override
  void didUpdateWidget(MonthCalendar old) {
    super.didUpdateWidget(old);
    final int month = _indexOf(widget.month);
    if (month == _month) return;
    // Turned from outside.
    _month = month;
    if (_picking) {
      _picking = false;
      _go(_open, 0);
    }
    if ((month - _at.value).abs() < 2) {
      _go(_at, month);
    } else {
      _at.jumpTo(month.toDouble());
    }
  }

  /// Whether it is being taken away, which calls off a swipe under way.
  bool _leaving = false;

  @override
  void deactivate() {
    _leaving = true;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _leaving = false;
  }

  @override
  void dispose() {
    _at.dispose();
    _open.dispose();
    super.dispose();
  }

  void _go(SliderSpring spring, num target) =>
      MediaQuery.disableAnimationsOf(context)
      ? spring.jumpTo(target.toDouble())
      : spring.springTo(target.toDouble());

  /// Says that [month] is the one now. Moving there is up to the caller.
  void _show(int month) {
    if (month == _month) return;
    setState(() => _month = month);
    widget.onMonthChanged(_monthAt(month));
  }

  void _turnTo(int month) {
    if (month < _first || month > _last) return;
    Haptics.selection();
    _show(month);
    _go(_at, month);
  }

  void _togglePicker() {
    setState(() => _picking = !_picking);
    _go(_open, _picking ? 1 : 0);
  }

  void _pull(double months) {
    _pulled += months;
    final double held = _pulled.clamp(_first.toDouble(), _last.toDouble());
    // Past either end it gives a little, and less and less.
    final double over = _pulled - held;
    _at.jumpTo(held + over / (1 + 4 * over.abs()));
    final int nearest = held.round();
    if (nearest != _month) Haptics.selection();
    _show(nearest);
  }

  void _letGo(double velocity, double width) {
    if (_leaving) return;
    // Not the nearest one: a touch that pulled nothing ends up here too, and
    // must not send back a month that is still sliding in from an arrow.
    var target = _month;
    if (velocity.abs() > _flick) {
      target = velocity < 0 ? _at.value.floor() + 1 : _at.value.ceil() - 1;
    }
    target = target.clamp(_first, _last);
    if (target != _month) Haptics.selection();
    _show(target);
    _go(_at, target);
    // On at the speed it was let go at, unless that is away from the target.
    final double speed = -velocity / width;
    if (_at.value != target && speed.sign == (target - _at.value).sign) {
      _at.kick(speed);
    }
  }

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.2,
    child: LayoutBuilder(
      builder: (context, box) {
        // A month slides over the whole width, so that its days leave at the
        // edge of the card.
        final double width = box.maxWidth;
        final double cell = (width - _side * 2) / 7;
        final double row = cell.clamp(
          40.0,
          widget.shape == DayShape.square ? 54.0 : 50.0,
        );
        // Kept for as long as nothing but the movement changes.
        final pages = <int, Widget>{};
        Widget page(int month) => pages[month] ??= RepaintBoundary(
          child: Padding(
            padding: _inset,
            child: _Days(month: month, calendar: widget, size: Size(cell, row)),
          ),
        );
        final Widget weekdays = Padding(
          padding: _inset,
          child: _weekdays(context),
        );
        final Widget wheel = Padding(
          padding: _inset,
          child: MonthWheel(
            key: ValueKey((_first, _last)),
            first: _first,
            last: _last,
            initial: _month,
            onChanged: (month) {
              if (!_picking) return;
              _at.jumpTo(month.toDouble());
              _show(month);
            },
          ),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(padding: _inset, child: _header(context, cell)),
              AnimatedBuilder(
                animation: _motion,
                builder: (context, _) {
                  final double open = _open.value.clamp(0.0, 1.0);
                  final double at = _at.value.clamp(
                    _first.toDouble(),
                    _last.toDouble(),
                  );
                  final int left = at.floor();
                  final double days =
                      _weekdaysHeight +
                      row *
                          lerpDouble(
                            _weeksOf(left),
                            _weeksOf(left + 1),
                            at - left,
                          )!;
                  return SizedBox(
                    height: lerpDouble(days, MonthWheel.height, open),
                    child: Stack(
                      children: [
                        if (open < 1)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: days,
                            child: _shown(
                              1 - open,
                              live: !_picking,
                              child: _swipeable(
                                width,
                                Stack(
                                  children: [
                                    weekdays,
                                    Positioned.fill(
                                      top: _weekdaysHeight,
                                      child: Stack(
                                        children: _slide(width, page),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        if (open > 0)
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: MonthWheel.height,
                            child: _shown(open, live: _picking, child: wheel),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _shown(double opacity, {required bool live, required Widget child}) =>
      IgnorePointer(
        ignoring: !live,
        child: ExcludeSemantics(
          excluding: !live,
          child: Opacity(opacity: opacity, child: child),
        ),
      );

  /// The month on show, and the one it is making way for while it slides.
  List<Widget> _slide(double width, Widget Function(int month) page) {
    final double at = _at.value;
    return [
      for (final month in [at.floor(), at.floor() + 1])
        if (month >= _first && month <= _last && (month - at).abs() < 1)
          Positioned(
            key: ValueKey(month),
            top: 0,
            left: (month - at) * width,
            width: width,
            // Only the month it now is can be touched, not the one leaving.
            child: IgnorePointer(
              ignoring: month != _month,
              child: Opacity(
                opacity: 1 - (month - at).abs(),
                child: page(month),
              ),
            ),
          ),
    ];
  }

  Widget _swipeable(double width, Widget child) => !widget.swipes
      ? child
      : GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragStart: (_) => _pulled = _at.value,
          onHorizontalDragUpdate: (drag) => _pull(-drag.delta.dx / width),
          onHorizontalDragEnd: (drag) =>
              _letGo(drag.primaryVelocity ?? 0, width),
          onHorizontalDragCancel: () => _letGo(0, width),
          child: child,
        );

  Widget _header(BuildContext context, double cell) {
    final ThemeData theme = Theme.of(context);
    final Color blue = GlassButtons.main(theme.brightness);
    final DateTime month = _monthAt(_month);
    final TextStyle style = theme.textTheme.titleLarge!.copyWith(
      fontSize: 19,
      height: 1.25,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    );
    return SizedBox(
      height: _headerHeight,
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Semantics(
                expanded: _picking,
                child: TextButton(
                  onPressed: _togglePicker,
                  style:
                      _bare(
                        theme.brightness,
                        ink: _picking
                            ? blue
                            : theme.textTheme.bodyLarge?.color ?? Colors.black,
                      ).copyWith(
                        textStyle: WidgetStatePropertyAll(style),
                        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.only(left: cell / 2 - 14, right: 10),
                        ),
                      ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RollingTitle(
                          words: [
                            DateFormat.MMMM().format(month),
                            DateFormat.y().format(month),
                          ],
                          rank: _month,
                        ),
                        const SizedBox(width: 1),
                        AnimatedBuilder(
                          animation: _open,
                          builder: (context, child) => Transform.rotate(
                            angle: _open.value * math.pi / 2,
                            child: child,
                          ),
                          child: Icon(
                            Icons.chevron_right,
                            size: 22,
                            color: blue,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _open,
            builder: (context, child) => _shown(
              1 - _open.value.clamp(0.0, 1.0),
              live: !_picking,
              child: child!,
            ),
            child: Row(
              children: [
                _arrow(
                  'Previous month',
                  Icons.chevron_left,
                  cell,
                  _month > _first ? () => _turnTo(_month - 1) : null,
                ),
                _arrow(
                  'Next month',
                  Icons.chevron_right,
                  cell,
                  _month < _last ? () => _turnTo(_month + 1) : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _arrow(
    String name,
    IconData icon,
    double width,
    VoidCallback? onPressed,
  ) {
    final Brightness brightness = Theme.of(context).brightness;
    return IconButton(
      tooltip: name,
      onPressed: onPressed,
      iconSize: 32,
      style: _bare(brightness, ink: GlassButtons.main(brightness)).copyWith(
        fixedSize: WidgetStatePropertyAll(Size(width, 44)),
        minimumSize: const WidgetStatePropertyAll(Size.zero),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      ),
      icon: Icon(icon),
    );
  }

  /// No glass around it. It dims while it is held, and gives like the rest.
  ButtonStyle _bare(Brightness brightness, {required Color ink}) {
    final color = WidgetStateProperty.resolveWith<Color>(
      (states) => ink.withValues(
        alpha: states.contains(WidgetState.disabled)
            ? 0.28
            : states.contains(WidgetState.pressed)
            ? 0.45
            : ink.a,
      ),
    );
    return GlassButtons.wordsOnly(
      ButtonStyle(
        foregroundColor: color,
        iconColor: color,
        backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
        animationDuration: const Duration(milliseconds: 130),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _weekdays(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle style = theme.textTheme.bodySmall!.copyWith(
      fontSize: 11.5,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: theme.textTheme.bodyLarge?.color?.withValues(alpha: 0.5),
    );
    // Any Sunday.
    final DateTime sunday = DateTime.utc(2023);
    return ExcludeSemantics(
      child: SizedBox(
        height: _weekdaysHeight,
        child: Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: Text(
                    DateFormat.E()
                        .format(sunday.add(Duration(days: i)))
                        .toUpperCase(),
                    maxLines: 1,
                    softWrap: false,
                    style: style,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The days of one month.
class _Days extends StatelessWidget {
  const _Days({
    required this.month,
    required this.calendar,
    required this.size,
  });

  final int month;
  final MonthCalendar calendar;

  /// Of the room for one day.
  final Size size;

  bool get _square => calendar.shape == DayShape.square;
  bool get _plain => calendar.markOf == null;

  /// How wide and tall a day is drawn.
  double get _plate => size.shortestSide - (_square ? 6 : 8);

  @override
  Widget build(BuildContext context) {
    final int blanks = _blanksOf(month);
    final int days = _daysOf(month);
    final int weeks = _weeksOf(month);
    final DateTime? selected = calendar.selectedDay;
    final DateTime today = DateTime.now();
    DateTime dayAt(int place) =>
        DateTime.utc(month ~/ 12, month % 12 + 1, place - blanks + 1);

    final int? selectedAt = selected != null && _indexOf(selected) == month
        ? blanks + selected.day - 1
        : null;
    Widget grid(Widget Function(DateTime day) dayOf) => Column(
      children: [
        for (var week = 0; week < weeks; week++)
          Row(
            children: [
              for (var place = week * 7; place < week * 7 + 7; place++)
                SizedBox.fromSize(
                  size: size,
                  child: place < blanks || place >= blanks + days
                      ? null
                      : dayOf(dayAt(place)),
                ),
            ],
          ),
      ],
    );

    return SizedBox(
      height: weeks * size.height,
      child: Stack(
        children: [
          grid((day) => _day(context, day, today)),
          if (selectedAt != null)
            _plain
                ? _fill(
                    context,
                    selectedAt,
                    grid(
                      (day) => Center(
                        child: _number(context, day, today, ink: Colors.white),
                      ),
                    ),
                  )
                : _ring(context, selectedAt),
        ],
      ),
    );
  }

  Offset _cornerOf(int place, double across) => Offset(
    place % 7 * size.width + (size.width - across) / 2,
    place ~/ 7 * size.height + (size.height - across) / 2,
  );

  /// Around the selected day. It glides from one to the next.
  Widget _ring(BuildContext context, int place) {
    final Color blue = GlassButtons.main(Theme.of(context).brightness);
    // In place of a square's own edge, and just outside a disc.
    final double across = _square ? _plate : _plate + 4;
    final Offset corner = _cornerOf(place, across);
    return AnimatedPositioned(
      duration: AppMotion.duration(context, AppMotion.emphasized),
      curve: AppMotion.settle,
      left: corner.dx,
      top: corner.dy,
      width: across,
      height: across,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: _square ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: _square ? DayShape._corners(across) : null,
            border: Border.all(color: blue, width: 2),
          ),
        ),
      ),
    );
  }

  /// The selected day filled with blue, which glides like the [_ring].
  ///
  /// It is a window onto the whole month in white on blue. So a number is white
  /// just where the blue is over it, on the way as well.
  Widget _fill(BuildContext context, int place, Widget whiteDays) =>
      Positioned.fill(
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: TweenAnimationBuilder<Offset>(
              tween: Tween(end: _cornerOf(place, _plate)),
              duration: AppMotion.duration(context, AppMotion.emphasized),
              curve: AppMotion.settle,
              builder: (context, corner, child) => ClipRRect(
                clipper: _Window(
                  corner & Size.square(_plate),
                  _square
                      ? DayShape._corners(_plate)
                      : BorderRadius.circular(_plate / 2),
                ),
                child: child,
              ),
              // White is easy to read on this blue in either theme.
              child: ColoredBox(color: AppTheme.primaryBlue, child: whiteDays),
            ),
          ),
        ),
      );

  Widget _number(
    BuildContext context,
    DateTime day,
    DateTime today, {
    required Color ink,
  }) {
    final bool isToday = DateUtils.isSameDay(day, today);
    final bool isSelected =
        DateUtils.isSameDay(day, calendar.selectedDay) ||
        calendar.pickOf?.call(day) != null;
    final Widget number = Text(
      '${day.day}',
      maxLines: 1,
      softWrap: false,
      style: Theme.of(context).textTheme.bodyLarge!.copyWith(
        fontSize: _square ? 17 : 18,
        height: 1.2,
        letterSpacing: 0,
        fontWeight: isToday || isSelected ? FontWeight.w700 : FontWeight.w600,
        color: ink,
      ),
    );
    if (!isToday || !_square) return number;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 1,
      children: [
        number,
        Container(
          width: 16,
          height: 3,
          decoration: BoxDecoration(
            color: ink,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      ],
    );
  }

  Widget _day(BuildContext context, DateTime day, DateTime today) {
    final ThemeData theme = Theme.of(context);
    final Color blue = GlassButtons.main(theme.brightness);
    final Color ink = theme.textTheme.bodyLarge?.color ?? Colors.black;
    final bool open =
        !DateUtils.dateOnly(
          day,
        ).isBefore(DateUtils.dateOnly(calendar.firstDay)) &&
        !DateUtils.dateOnly(day).isAfter(DateUtils.dateOnly(calendar.lastDay));
    final bool isToday = DateUtils.isSameDay(day, today);
    final DayPick? pick = open ? calendar.pickOf?.call(day) : null;
    final bool isPicked = pick == DayPick.picked;
    final bool isSelected =
        pick != null || DateUtils.isSameDay(day, calendar.selectedDay);
    final DayMark? mark = open ? calendar.markOf?.call(day) : null;
    BoxDecoration plate = calendar.shape._plate(
      context,
      mark,
      size: _plate,
      edged: !isSelected,
    );
    if (pick != null) {
      plate = plate.copyWith(
        color: AppTheme.primaryBlue.withValues(alpha: isPicked ? 1 : 0.2),
      );
    }

    final Widget face = Center(
      child: AnimatedContainer(
        duration: AppMotion.duration(context, AppMotion.standard),
        width: _plate,
        height: _plate,
        alignment: Alignment.center,
        decoration: plate,
        child: _number(
          context,
          day,
          today,
          ink: isPicked
              ? Colors.white
              : isToday
              ? blue
              : !open
              ? ink.withValues(alpha: 0.2)
              : mark == DayMark.off
              ? ink.withValues(alpha: 0.5)
              : ink,
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: open,
      selected: isSelected,
      label: [
        DateFormat.yMMMMEEEEd().format(day),
        if (isToday) 'today',
        if (mark != null) mark.label,
      ].join(', '),
      excludeSemantics: true,
      onTap: open ? () => _pick(day) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: open ? () => _pick(day) : null,
        child: Jelly(enabled: open, child: face),
      ),
    );
  }

  void _pick(DateTime day) {
    if (DateUtils.isSameDay(day, calendar.selectedDay)) return;
    Haptics.selection();
    calendar.onDaySelected(day);
  }
}

/// Lets through one rounded box of what it clips.
class _Window extends CustomClipper<RRect> {
  const _Window(this.box, this.corners);

  final Rect box;
  final BorderRadius corners;

  @override
  RRect getClip(Size size) => corners.toRRect(box);

  @override
  bool shouldReclip(_Window old) => old.box != box || old.corners != corners;
}
