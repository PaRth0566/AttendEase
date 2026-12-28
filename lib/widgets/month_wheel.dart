import 'dart:async' show scheduleMicrotask;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/haptics.dart';
import '../theme/app_motion.dart';

/// Two wheels, one of months and one of years, turned like a drum.
///
/// They hold only the months from [first] to [last], in order, and the years
/// those are in. Turning past December takes the year along, and turning the year
/// goes to the same month there, or the nearest one there is.
///
/// Months are counted from year 0, as `year * 12 + month - 1`.
class MonthWheel extends StatefulWidget {
  const MonthWheel({
    super.key,
    required this.first,
    required this.last,
    required this.initial,
    required this.onChanged,
  });

  final int first;
  final int last;
  final int initial;

  /// Called as each month goes by.
  final ValueChanged<int> onChanged;

  static const double height = 252;

  @override
  State<MonthWheel> createState() => _MonthWheelState();
}

class _MonthWheelState extends State<MonthWheel> {
  static const double _row = 40;

  late final int _firstYear = widget.first ~/ 12;

  late int _month = widget.initial.clamp(widget.first, widget.last);
  late final _months = FixedExtentScrollController(initialItem: _monthItem);
  late final _years = FixedExtentScrollController(initialItem: _yearItem);

  /// Rolls under way that only keep a wheel in step with the other one.
  int _monthsFollowing = 0;
  int _yearsFollowing = 0;

  int get _monthItem => _month - widget.first;
  int get _yearItem => _month ~/ 12 - _firstYear;

  @override
  void dispose() {
    _months.dispose();
    _years.dispose();
    super.dispose();
  }

  void _choose(int month) {
    if (month == _month) return;
    setState(() => _month = month);
    Haptics.selection();
    widget.onChanged(month);
  }

  void _monthTurned(int item) {
    if (_monthsFollowing > 0) return;
    final int year = _yearItem;
    _choose(widget.first + item);
    if (_yearItem != year) _followMonth();
  }

  void _yearTurned(int item) {
    if (_yearsFollowing > 0) return;
    final int month = (_firstYear + item) * 12 + _month % 12;
    _choose(month.clamp(widget.first, widget.last));
    _followYear();
  }

  Future<void> _followMonth() async {
    _yearsFollowing++;
    await _roll(_years, _yearItem);
    _yearsFollowing--;
    _settle();
  }

  Future<void> _followYear() async {
    _monthsFollowing++;
    await _roll(_months, _monthItem);
    _monthsFollowing--;
    _settle();
  }

  /// A finger can stop a wheel on its way to follow the other.
  void _settle() {
    if (!mounted || _monthsFollowing > 0 || _yearsFollowing > 0) return;
    if (_months.selectedItem != _monthItem) {
      _monthTurned(_months.selectedItem);
    } else if (_years.selectedItem != _yearItem) {
      _followMonth();
    }
  }

  bool _onStop(ScrollEndNotification _) {
    // The wheel is still in the middle of stopping.
    scheduleMicrotask(_settle);
    return false;
  }

  Future<void> _roll(FixedExtentScrollController wheel, int item) async {
    final Duration time = AppMotion.duration(context, AppMotion.emphasized);
    if (time == Duration.zero) return wheel.jumpToItem(item);
    await wheel.animateToItem(item, duration: time, curve: AppMotion.enter);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    return SizedBox(
      height: MonthWheel.height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: _row,
            decoration: ShapeDecoration(
              color: dark ? const Color(0x1FFFFFFF) : const Color(0x0F1B2333),
              shape: const StadiumBorder(),
            ),
          ),
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x00000000),
                Color(0xFF000000),
                Color(0xFF000000),
                Color(0x00000000),
              ],
              stops: [0, 0.32, 0.68, 1],
            ).createShader(rect),
            child: NotificationListener<ScrollEndNotification>(
              onNotification: _onStop,
              child: Row(
                children: [
                  Expanded(
                    flex: 62,
                    child: _wheel(
                      name: 'Month',
                      controller: _months,
                      onTurned: _monthTurned,
                      labels: [
                        for (var m = widget.first; m <= widget.last; m++)
                          DateFormat.MMMM().format(DateTime(2000, m % 12 + 1)),
                      ],
                      chosen: _monthItem,
                    ),
                  ),
                  Expanded(
                    flex: 30,
                    child: _wheel(
                      name: 'Year',
                      controller: _years,
                      onTurned: _yearTurned,
                      labels: [
                        for (var y = _firstYear; y <= widget.last ~/ 12; y++)
                          '$y',
                      ],
                      chosen: _yearItem,
                    ),
                  ),
                  const Spacer(flex: 8),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _wheel({
    required String name,
    required FixedExtentScrollController controller,
    required ValueChanged<int> onTurned,
    required List<String> labels,
    required int chosen,
  }) {
    final ThemeData theme = Theme.of(context);
    final TextStyle style = theme.textTheme.titleMedium!.copyWith(
      fontSize: 20,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    );
    String? labelAt(int index) =>
        index < 0 ? null : labels.elementAtOrNull(index);
    final String? next = labelAt(chosen + 1);
    final String? previous = labelAt(chosen - 1);

    return Semantics(
      container: true,
      label: name,
      value: labels[chosen],
      increasedValue: next,
      decreasedValue: previous,
      onIncrease: next == null ? null : () => _roll(controller, chosen + 1),
      onDecrease: previous == null ? null : () => _roll(controller, chosen - 1),
      excludeSemantics: true,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: ListWheelScrollView.useDelegate(
          controller: controller,
          physics: const FixedExtentScrollPhysics(),
          itemExtent: _row,
          diameterRatio: 1.08,
          squeeze: 1.29,
          // Flat, like a drum seen from far away.
          perspective: 0.0001,
          onSelectedItemChanged: onTurned,
          childDelegate: ListWheelChildBuilderDelegate(
            childCount: labels.length,
            builder: (context, index) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _roll(controller, index),
              child: Center(
                child: AnimatedOpacity(
                  duration: AppMotion.duration(context, AppMotion.fast),
                  opacity: index == chosen ? 1 : 0.55,
                  child: Text(
                    labels[index],
                    maxLines: 1,
                    softWrap: false,
                    style: style,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
