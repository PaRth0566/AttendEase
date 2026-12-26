import 'dart:async' show scheduleMicrotask;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/haptics.dart';
import '../theme/app_motion.dart';

/// Two wheels, one of months and one of years, turned like a drum.
///
/// Every month can be turned to, but only [first] to [last] can be chosen. The
/// others are fainter, and the wheels roll back from them to the nearest one.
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

  /// Called as each month that can be chosen goes by.
  final ValueChanged<int> onChanged;

  static const double height = 252;

  @override
  State<MonthWheel> createState() => _MonthWheelState();
}

class _MonthWheelState extends State<MonthWheel> {
  static const double _row = 40;

  /// Years on show either side of the ones that can be chosen.
  static const int _spareYears = 4;

  late final int _firstYear = widget.first ~/ 12 - _spareYears;
  late final int _years = widget.last ~/ 12 + _spareYears - _firstYear + 1;

  late int _month = widget.initial % 12;
  late int _year = widget.initial ~/ 12;
  late final _months = FixedExtentScrollController(initialItem: _month);
  late final _yearsAt = FixedExtentScrollController(
    initialItem: _year - _firstYear,
  );

  int get _turnedTo => _year * 12 + _month;

  int get _nearest => _turnedTo.clamp(widget.first, widget.last);

  @override
  void dispose() {
    _months.dispose();
    _yearsAt.dispose();
    super.dispose();
  }

  void _turned({int? month, int? year}) {
    setState(() {
      _month = month ?? _month;
      _year = year ?? _year;
    });
    Haptics.selection();
    if (_turnedTo == _nearest) widget.onChanged(_turnedTo);
  }

  bool _onStop(ScrollEndNotification _) {
    // The wheel is still in the middle of stopping.
    scheduleMicrotask(() {
      if (!mounted || _turnedTo == _nearest) return;
      final int month = _nearest % 12;
      final int year = _nearest ~/ 12;
      // The short way round.
      final int turn = (month - _month + 6) % 12 - 6;
      if (turn != 0) _roll(_months, _months.selectedItem + turn);
      if (year != _year) _roll(_yearsAt, year - _firstYear);
    });
    return false;
  }

  void _roll(FixedExtentScrollController wheel, int item) {
    final Duration time = AppMotion.duration(context, AppMotion.emphasized);
    if (time == Duration.zero) return wheel.jumpToItem(item);
    wheel.animateToItem(item, duration: time, curve: AppMotion.enter);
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
                      onTurned: (month) => _turned(month: month),
                      labels: [
                        for (var month = 1; month <= 12; month++)
                          DateFormat.MMMM().format(DateTime(2000, month)),
                      ],
                      chosen: _month,
                      endless: true,
                      offered: (month) => _offers(_year * 12 + month),
                    ),
                  ),
                  Expanded(
                    flex: 30,
                    child: _wheel(
                      name: 'Year',
                      controller: _yearsAt,
                      onTurned: (item) => _turned(year: _firstYear + item),
                      labels: [
                        for (var i = 0; i < _years; i++) '${_firstYear + i}',
                      ],
                      chosen: _year - _firstYear,
                      offered: (item) =>
                          _firstYear + item >= widget.first ~/ 12 &&
                          _firstYear + item <= widget.last ~/ 12,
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

  bool _offers(int month) => month >= widget.first && month <= widget.last;

  Widget _wheel({
    required String name,
    required FixedExtentScrollController controller,
    required ValueChanged<int> onTurned,
    required List<String> labels,
    required int chosen,
    required bool Function(int item) offered,
    bool endless = false,
  }) {
    final ThemeData theme = Theme.of(context);
    final TextStyle style = theme.textTheme.titleMedium!.copyWith(
      fontSize: 20,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
    );
    // An endless wheel counts on past its ends, so the item tapped is the
    // nearest one of that name.
    int itemOf(int index) {
      if (!endless) return index;
      final int half = labels.length ~/ 2;
      final int turn = (index - chosen + half) % labels.length - half;
      return controller.selectedItem + turn;
    }

    final items = [
      for (final (index, label) in labels.indexed)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _roll(controller, itemOf(index)),
          child: Center(
            child: AnimatedOpacity(
              duration: AppMotion.duration(context, AppMotion.fast),
              opacity: index == chosen
                  ? 1
                  : offered(index)
                  ? 0.55
                  : 0.3,
              child: Text(label, maxLines: 1, softWrap: false, style: style),
            ),
          ),
        ),
    ];
    String? labelAt(int index) => endless
        ? labels[index % labels.length]
        : labels.elementAtOrNull(index < 0 ? labels.length : index);

    return Semantics(
      container: true,
      label: name,
      value: labels[chosen],
      increasedValue: labelAt(chosen + 1),
      decreasedValue: labelAt(chosen - 1),
      onIncrease: () => _roll(controller, controller.selectedItem + 1),
      onDecrease: () => _roll(controller, controller.selectedItem - 1),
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
          childDelegate: endless
              ? ListWheelChildLoopingListDelegate(children: items)
              : ListWheelChildListDelegate(children: items),
        ),
      ),
    );
  }
}
