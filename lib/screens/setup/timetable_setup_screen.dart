import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/subject_dao.dart';
import '../../database/timetable_dao.dart';
import '../../models/subject.dart';
import '../../router/app_router.dart';
import '../../services/app_refresh_bus.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../services/timetable_service.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/glass_menu_picker.dart';
import '../../widgets/liquid_tab_bar.dart';
import '../../widgets/setup_page.dart';
import '../../widgets/timetable_questions.dart';

class TimetableSetupScreen extends StatefulWidget {
  final bool isEditMode;

  const TimetableSetupScreen({super.key, this.isEditMode = false});

  @override
  State<TimetableSetupScreen> createState() => _TimetableSetupScreenState();
}

class _TimetableSetupScreenState extends State<TimetableSetupScreen> {
  final SubjectDao _subjectDao = SubjectDao();
  final TimetableDao _timetableDao = TimetableDao();

  final Map<int, String> _days = {
    1: 'Monday',
    2: 'Tuesday',
    3: 'Wednesday',
    4: 'Thursday',
    5: 'Friday',
    6: 'Saturday',
  };

  int _selectedDay = 1;
  int _activeSemester = 1;
  String _collegeType = 'degree';
  String _term = 'FYJC';
  List<Subject> _allSubjects = [];
  List<Subject> _daySubjects = [];

  /// The day as it is stored, to tell an edit from a look.
  List<int?> _storedDay = const [];
  Subject? _selectedSubject;
  bool _switchingDay = false;

  /// The day last asked for. It can be ahead of the one on show.
  int _wantedDay = 1;

  @override
  void initState() {
    super.initState();
    AppRefreshBus.instance.addListener(_onTimetableChanged);
    _initData();
  }

  @override
  void dispose() {
    AppRefreshBus.instance.removeListener(_onTimetableChanged);
    super.dispose();
  }

  /// An answered question changes the day on show. An edit in progress stays.
  void _onTimetableChanged() {
    final edited = !listEquals([for (final s in _daySubjects) s.id], _storedDay);
    if (!_switchingDay && !edited) _loadDay();
  }

  Future<void> _initData() async {
    final prefs = await SharedPreferences.getInstance();
    _activeSemester = prefs.getInt('semester') ?? 1;
    _collegeType = prefs.getString('college_type') ?? 'degree';
    _term =
        prefs.getString('term') ??
        (_activeSemester == 12 || _activeSemester == 2 ? 'SYJC' : 'FYJC');

    final data = await _subjectDao.getSubjectsBySemester(_activeSemester);
    if (!mounted) return;
    setState(() => _allSubjects = data);
    await _loadDay();
  }

  Future<void> _loadDay() async {
    final entries = await _timetableDao.getEntriesForDay(
      _selectedDay,
      _activeSemester,
    );
    if (!mounted) return;

    setState(() {
      _daySubjects = entries
          .map(
            (e) => _allSubjects.firstWhere(
              (s) => s.id == e.subjectId,
              orElse: () => Subject(
                name: 'Unknown',
                requiredPercent: 0,
                semester: _activeSemester,
              ),
            ),
          )
          .where((s) => s.id != null)
          .toList();
      _storedDay = [for (final s in _daySubjects) s.id];
    });
  }

  Future<void> _saveDay() async {
    final day = [for (final s in _daySubjects) s.id];
    if (listEquals(day, _storedDay)) return;
    // Remembered as the student's own, so the next report doesn't undo it.
    await const TimetableService().saveEditedDays(_activeSemester, {
      _selectedDay: [for (final s in _daySubjects) s.name],
    });
    _storedDay = day;
  }

  Future<void> _finishSetup() async {
    if (_switchingDay) return;
    await _saveDay();
    if (!mounted) return;

    if (widget.isEditMode) {
      // Auto-sync after editing timetable
      CloudSyncService().backupDataToCloud();

      Haptics.success();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Timetable updated!')));
      context.popOnce();
    } else {
      await _completeSetupAndNavigate();
    }
  }

  Future<void> _completeSetupAndNavigate() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_setup_complete', true);

    // The router memoises "has setup data?" in a static cache. During
    // onboarding that cache was set to false (no subjects existed yet). Now
    // that subjects are persisted, refresh it — otherwise the /app/dashboard
    // redirect below sees the stale `false` and bounces us straight back to
    // /setup, restarting the wizard in an endless loop.
    AppRouter.markSetupComplete();

    await CloudSyncService().backupDataToCloud();

    if (!mounted) return;
    Haptics.success();
    context.go('/app/dashboard');
  }

  Future<void> _selectDay(int day) async {
    _wantedDay = day;
    // Saving and loading use the same list, so one day has to finish before
    // the next starts, or its lectures end up on the wrong day. The bar has
    // already moved, so the day it is on by then is the one to end on.
    if (_switchingDay) return;
    _switchingDay = true;
    try {
      while (mounted && _wantedDay != _selectedDay) {
        await _saveDay();
        if (!mounted) return;
        setState(() => _selectedDay = _wantedDay);
        await _loadDay();
      }
    } finally {
      _switchingDay = false;
    }
  }

  void _addLecture() {
    final subject = _selectedSubject;
    if (subject == null || _switchingDay) return;
    setState(() {
      _daySubjects.add(subject);
      _selectedSubject = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SetupPage(
      title: !widget.isEditMode
          ? 'Set Your Weekly Timetable'
          : _collegeType == 'junior'
          ? 'Edit $_term Timetable'
          : 'Edit Sem $_activeSemester Timetable',
      subtitle: 'Pick a day and add its lectures, 1 hour each.',
      scrolls: false,
      onBack: () => Navigator.pop(context),
      onNext: _finishSetup,
      nextLabel: widget.isEditMode ? 'Save' : 'Finish',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.isEditMode)
            const TimetableQuestionsCard(
              padding: EdgeInsets.only(bottom: AppDimens.space16),
            ),
          _dayPicker(),
          const SizedBox(height: AppDimens.space16),
          _addField(),
          const SizedBox(height: AppDimens.space16),
          Expanded(child: _lectureList(theme)),
        ],
      ),
    );
  }

  /// All six days at once, so none hides off the edge of the screen.
  Widget _dayPicker() {
    final days = _days.keys.toList();
    return Padding(
      // Room for the lens to be pulled past either end.
      padding: const EdgeInsets.symmetric(horizontal: AppDimens.space8),
      child: LiquidTabBar(
        tabs: [
          for (final name in _days.values)
            (label: name.substring(0, 3), name: name),
        ],
        // The day last tapped, so the bar never goes back to one still loading.
        selectedIndex: days.indexOf(_wantedDay),
        onChanged: (index) {
          Haptics.selection();
          _selectDay(days[index]);
        },
      ),
    );
  }

  Widget _addField() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppDimens.space8,
      children: [
        Expanded(
          child: GlassMenuPicker<Subject>(
            semanticLabel: 'Subject',
            hint: 'Select subject',
            value: _selectedSubject,
            items: [
              for (final subject in _allSubjects)
                (value: subject, label: subject.name),
            ],
            onChanged: (subject) => setState(() => _selectedSubject = subject),
          ),
        ),
        SetupAddButton(
          tooltip: 'Add lecture',
          onPressed: _selectedSubject == null ? null : _addLecture,
        ),
      ],
    );
  }

  Widget _lectureList(ThemeData theme) {
    final day = _days[_selectedDay]!;
    if (_daySubjects.isEmpty) {
      // Scrollable so the message can't overflow when the space is short
      // (small phones, large text).
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: AppDimens.space24),
        child: Column(
          spacing: AppDimens.space4,
          children: [
            Text('No lectures on $day', style: theme.textTheme.titleMedium),
            Text(
              'Choose a subject above and tap plus.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      );
    }
    final muted = theme.textTheme.bodyMedium?.color;
    return SingleChildScrollView(
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (index, subject) in _daySubjects.indexed) ...[
              if (index > 0) const Divider(height: 1, indent: 48),
              ListTile(
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 16,
                  end: 8,
                ),
                minTileHeight: 56,
                minLeadingWidth: 20,
                horizontalTitleGap: AppDimens.space12,
                leading: Text(
                  '${index + 1}',
                  style: theme.textTheme.bodyMedium,
                ),
                title: Text(
                  subject.name,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                  ),
                ),
                trailing: IconButton(
                  tooltip: 'Remove lecture ${index + 1}',
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 22,
                    color: muted,
                  ),
                  onPressed: () => setState(() => _daySubjects.removeAt(index)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
