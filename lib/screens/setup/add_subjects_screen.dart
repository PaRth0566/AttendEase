import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/attendance_dao.dart';
import '../../database/subject_dao.dart';
import '../../database/timetable_dao.dart';
import '../../models/subject.dart';
import '../../services/app_refresh_bus.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../services/pdf_attendance_import_service.dart';
import '../../services/timetable_service.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/setup_page.dart';
import '../../theme/glass_button.dart';
import '../../widgets/app_buttons.dart';

/// As long as the longest name read from a report.
final List<TextInputFormatter> _nameLimit = [
  LengthLimitingTextInputFormatter(80),
];

class AddSubjectsScreen extends StatefulWidget {
  final bool isEditMode;

  const AddSubjectsScreen({super.key, this.isEditMode = false});

  @override
  State<AddSubjectsScreen> createState() => _AddSubjectsScreenState();
}

class _AddSubjectsScreenState extends State<AddSubjectsScreen> {
  final TextEditingController _subjectController = TextEditingController();
  final SubjectDao _subjectDao = SubjectDao();
  final TimetableDao _timetableDao = TimetableDao();

  List<Subject> _subjects = [];
  final List<int> _deletedSubjectIds = [];

  int _activeSemester = 1;
  String _collegeType = 'degree';
  String _term = 'FYJC';
  double _defaultRequiredPercent = 70.0;

  @override
  void initState() {
    super.initState();
    _loadSubjects();
  }

  @override
  void dispose() {
    _subjectController.dispose();
    super.dispose();
  }

  Future<void> _loadSubjects() async {
    final prefs = await SharedPreferences.getInstance();
    _activeSemester = prefs.getInt('semester') ?? 1;
    _collegeType = prefs.getString('college_type') ?? 'degree';
    _term =
        prefs.getString('term') ??
        (_activeSemester == 12 || _activeSemester == 2 ? 'SYJC' : 'FYJC');
    _defaultRequiredPercent =
        prefs.getDouble('subject_required_attendance') ?? 70.0;

    final data = await _subjectDao.getSubjectsBySemester(_activeSemester);
    if (!mounted) return;

    setState(() {
      _subjects = data.toList();
      _deletedSubjectIds.clear();
    });
  }

  void _addSubject() {
    final name = _subjectController.text.trim();
    if (name.isEmpty) {
      _showError('Subject name cannot be empty');
      return;
    }
    if (_isTaken(name)) {
      _showError('$name is already in your list');
      return;
    }

    setState(() {
      _subjects.add(
        Subject(
          name: name,
          requiredPercent: _defaultRequiredPercent,
          semester: _activeSemester,
        ),
      );
    });

    _subjectController.clear();
    FocusScope.of(context).unfocus();
  }

  /// Reports find a subject by name, so two that read the same would have one of
  /// them take every lecture and the other none.
  bool _isTaken(String name, {Subject? except}) {
    final key = PdfAttendanceImportService.nameKey(name);
    return _subjects.any(
      (s) => !identical(s, except) &&
          PdfAttendanceImportService.nameKey(s.name) == key,
    );
  }

  Future<void> _editSubject(int index) async {
    final subject = _subjects[index];
    final newName = await showAppDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(name: subject.name),
    );
    if (newName == null || !mounted) return;
    if (_isTaken(newName, except: subject)) {
      _showError('$newName is already in your list');
      return;
    }
    setState(() {
      _subjects[index] = Subject(
        id: subject.id,
        name: newName,
        requiredPercent: subject.requiredPercent,
        semester: subject.semester,
      );
    });
  }

  Future<void> _deleteSubject(int index) async {
    final subject = _subjects[index];
    final id = subject.id;
    if (id != null) {
      final records = await AttendanceDao().countForSubjects([id]);
      if (!mounted) return;
      if (records > 0 && !await _confirmDelete(subject.name, records)) return;
      if (!mounted) return;
    }
    Haptics.heavy();
    setState(() {
      if (_subjects.remove(subject) && id != null) _deletedSubjectIds.add(id);
    });
  }

  Future<bool> _confirmDelete(String name, int records) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $name?'),
        content: Text(
          'Its $records attendance ${records == 1 ? 'record' : 'records'} and '
          'timetable slots will be deleted too when you save. This can\'t be '
          'undone.',
        ),
        actions: dialogActions([
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: GlassButtons.destructive(context),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ]),
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _saveAndProceed() async {
    for (final id in _deletedSubjectIds) {
      await _subjectDao.deleteSubject(id);
    }

    final before = {
      for (final s in await _subjectDao.getSubjectsBySemester(_activeSemester))
        s.id: s.name,
    };
    await const TimetableService().renameSubjects(_activeSemester, {
      for (final s in _subjects)
        if (before[s.id] case final old? when old != s.name) old: s.name,
    });

    for (final subject in _subjects) {
      if (subject.id == null) {
        await _subjectDao.insertSubject(subject);
      } else {
        await _subjectDao.updateSubject(subject);
      }
    }

    await _loadSubjects();

    // Ensure every subject has a seed slot (day=0) for calendar attendance
    final savedSubjects = await _subjectDao.getSubjectsBySemester(
      _activeSemester,
    );
    for (final sub in savedSubjects) {
      await _timetableDao.ensureSeedEntry(sub.id!);
    }

    // The tabs stay open behind this page and show these subjects.
    AppRefreshBus.instance.refreshAll();
    if (!mounted) return;

    // Auto-sync after saving subjects
    CloudSyncService().backupDataToCloud();

    if (widget.isEditMode) {
      Haptics.success();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Subjects saved successfully')),
      );
      context.popOnce();
    } else {
      context.go('/setup/basic/criteria/subjects/timetable');
    }
  }

  void _showError(String msg) {
    Haptics.error();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJunior = _collegeType == 'junior';

    return SetupPage(
      title: !widget.isEditMode
          ? 'Add Your Subjects'
          : isJunior
          ? 'Edit $_term Subjects'
          : 'Edit Sem $_activeSemester Subjects',
      subtitle: widget.isEditMode
          ? 'Tap a subject to rename it'
          : isJunior
          ? 'Add all subjects for this term'
          : 'Add all subjects for this semester',
      scrolls: false,
      onBack: () => Navigator.pop(context),
      onNext: _subjects.isEmpty ? null : _saveAndProceed,
      nextLabel: widget.isEditMode ? 'Save' : 'Next',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _addField(theme),
          const SizedBox(height: AppDimens.space16),
          Expanded(child: _subjectList(theme)),
        ],
      ),
    );
  }

  Widget _addField(ThemeData theme) {
    return Row(
      spacing: AppDimens.space8,
      children: [
        Expanded(
          child: TextField(
            controller: _subjectController,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            inputFormatters: _nameLimit,
            onSubmitted: (_) => _addSubject(),
            style: theme.textTheme.bodyLarge,
            decoration: InputDecoration(
              hintText: 'Enter subject name',
              filled: true,
              fillColor: theme.cardColor,
            ),
          ),
        ),
        SetupAddButton(tooltip: 'Add subject', onPressed: _addSubject),
      ],
    );
  }

  Widget _subjectList(ThemeData theme) {
    if (_subjects.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: AppDimens.space24),
          child: Text(
            'No subjects yet. Type a name above and tap plus.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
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
            for (final (index, subject) in _subjects.indexed) ...[
              if (index > 0) const Divider(height: 1, indent: 16),
              ListTile(
                contentPadding: const EdgeInsetsDirectional.only(
                  start: 16,
                  end: 8,
                ),
                minTileHeight: 56,
                title: Text(
                  subject.name,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                  ),
                ),
                onTap: () => _editSubject(index),
                trailing: IconButton(
                  tooltip: 'Delete ${subject.name}',
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 22,
                    color: muted,
                  ),
                  onPressed: () => _deleteSubject(index),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name});

  final String name;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename subject'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        inputFormatters: _nameLimit,
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(hintText: 'Subject name'),
      ),
      actions: dialogActions([
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ]),
    );
  }
}
