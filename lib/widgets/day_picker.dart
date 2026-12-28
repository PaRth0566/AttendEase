import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'app_buttons.dart';
import 'app_overlays.dart';
import 'month_calendar.dart';

/// Asks for a day from [firstDate] to [lastDate], on the app's own calendar.
///
/// Takes the place of Flutter's `showDatePicker`. An [initialDate] outside the
/// range is moved to the nearest end of it.
Future<DateTime?> pickDay({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String title = 'Pick a date',
}) => showAppDialog<DateTime>(
  context: context,
  builder: (_) => DayPickerDialog(
    initialDate: initialDate,
    firstDate: firstDate,
    lastDate: lastDate,
    title: title,
  ),
);

class DayPickerDialog extends StatefulWidget {
  const DayPickerDialog({
    super.key,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
    required this.title,
  });

  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;
  final String title;

  @override
  State<DayPickerDialog> createState() => _DayPickerDialogState();
}

class _DayPickerDialogState extends State<DayPickerDialog> {
  late final DateTime _first = DateUtils.dateOnly(widget.firstDate);
  late final DateTime _last = DateUtils.dateOnly(widget.lastDate);
  late DateTime _day = _clamp(DateUtils.dateOnly(widget.initialDate));
  late DateTime _month = _day;

  DateTime _clamp(DateTime day) => day.isBefore(_first)
      ? _first
      : day.isAfter(_last)
      ? _last
      : day;

  @override
  Widget build(BuildContext context) => CalendarDialog(
    title: widget.title,
    note: DateFormat('EEEE, d MMMM yyyy').format(_day),
    calendar: MonthCalendar(
      firstDay: _first,
      lastDay: _last,
      month: _month,
      onMonthChanged: (month) => setState(() => _month = month),
      selectedDay: _day,
      // The calendar counts in UTC days, and the rest of the app in local ones.
      onDaySelected: (day) => setState(() => _day = DateUtils.dateOnly(day)),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _day),
        child: const Text('Done'),
      ),
    ],
  );
}

/// The frame of every pop-up with a calendar in it.
class CalendarDialog extends StatelessWidget {
  const CalendarDialog({
    super.key,
    required this.title,
    required this.note,
    required this.calendar,
    required this.actions,
  });

  final String title;

  /// What is picked, or what to do.
  final String note;
  final MonthCalendar calendar;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // Not an AlertDialog: that one asks how tall its content would like to be,
    // which a calendar that fits itself to its width cannot say.
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 22, 24, 4),
                      child: Semantics(
                        namesRoute: true,
                        header: true,
                        child: Text(
                          title,
                          style:
                              theme.dialogTheme.titleTextStyle ??
                              theme.textTheme.titleLarge,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
                      child: Text(note, style: theme.textTheme.bodySmall),
                    ),
                    calendar,
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(children: dialogActions(actions)),
            ),
          ],
        ),
      ),
    );
  }
}
