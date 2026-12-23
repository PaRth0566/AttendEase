import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/attendance_dao.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../services/local_pdf_parser.dart';
import '../../services/pdf_attendance_import_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/college_section_selector.dart';
import '../../widgets/setup_page.dart';

class BasicInfoScreen extends StatefulWidget {
  final bool isEditMode;
  final Map<String, dynamic>? prefilledData;

  const BasicInfoScreen({
    super.key,
    required this.isEditMode,
    this.prefilledData,
  });

  @override
  State<BasicInfoScreen> createState() => _BasicInfoScreenState();
}

class _BasicInfoScreenState extends State<BasicInfoScreen> {
  final _nameController = TextEditingController();
  final _courseController = TextEditingController();
  final _yearController = TextEditingController();

  String _collegeType = 'degree';
  String _selectedTerm = 'FYJC';
  int _selectedSemester = 1;

  /// Whether the academic period (semester or term) came from the uploaded report.
  /// False when the report's header did not name one, which the field then says
  /// so the student can correct it before the import runs.
  bool _periodFromReport = false;

  /// Whether the report itself says which college it is from, so there is
  /// nothing to ask. Manual setup, editing, and a report that names neither
  /// still show the choice.
  bool _sectionFromReport = false;

  DateTime? _startDate;
  DateTime? _endDate;

  /// True while [_saveAndNext] is writing prefs and importing the PDF. Drives
  /// the Next button's spinner and blocks a second submit — a fast double-tap
  /// previously fired the import twice and double-wrote rows.
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.isEditMode) {
      _loadSavedData();
    } else if (widget.prefilledData != null) {
      _loadPrefilledData();
    }
  }

  void _loadPrefilledData() {
    final data = widget.prefilledData!;
    _nameController.text =
        data['name']?.toString() ?? data['studentName']?.toString() ?? '';
    _courseController.text = data['course']?.toString() ?? '';
    _yearController.text = data['year']?.toString() ?? '';
    if (data['startDate'] != null && data['startDate'].toString().isNotEmpty) {
      _startDate = DateTime.tryParse(data['startDate']);
    }
    if (data['endDate'] != null && data['endDate'].toString().isNotEmpty) {
      _endDate = DateTime.tryParse(data['endDate']);
    }

    final rawCollege = data['collegeType']?.toString();
    final rawTerm = data['term']?.toString();
    final rawSem = data['semester']?.toString();

    // Determine if junior college: explicit collegeType or detected junior term markers
    final detectedJuniorTerm = (rawTerm == 'SYJC' || rawTerm == 'FYJC')
        ? rawTerm
        : (rawSem == 'SYJC' || rawSem == 'FYJC')
        ? rawSem
        : LocalPdfParser.extractJuniorCollegeTerm(rawTerm ?? '') ??
              LocalPdfParser.extractJuniorCollegeTerm(rawSem ?? '') ??
              LocalPdfParser.extractJuniorCollegeTerm(
                data['course']?.toString() ?? '',
              );

    final isJunior = rawCollege == 'junior' || detectedJuniorTerm != null;

    if (isJunior) {
      _sectionFromReport = true;
      _collegeType = 'junior';
      final term =
          detectedJuniorTerm ??
          (rawTerm != null && (rawTerm == 'SYJC' || rawTerm == 'FYJC')
              ? rawTerm
              : null);
      if (term != null) {
        _selectedTerm = term;
        _periodFromReport = true;
      } else {
        _selectedTerm = 'FYJC';
        _periodFromReport = false;
      }
      _selectedSemester = _selectedTerm == 'SYJC' ? 12 : 11;
    } else {
      _collegeType = 'degree';
      final parsedSem = data['semesterNumber'];
      final semNum = parsedSem is int
          ? parsedSem
          : LocalPdfParser.semesterNumberFrom(rawSem ?? '');

      _selectedSemester = (semNum ?? _selectedSemester).clamp(1, _maxSemester);
      _periodFromReport = semNum != null;
      _sectionFromReport = semNum != null || rawCollege == 'degree';
    }
  }

  /// Highest semester the dropdown offers.
  static const int _maxSemester = 8;

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _nameController.text = prefs.getString('full_name') ?? '';
      _courseController.text = prefs.getString('course') ?? '';
      _yearController.text = prefs.getString('year') ?? '';
      _collegeType = prefs.getString('college_type') ?? 'degree';
      _selectedTerm = prefs.getString('term') ?? 'FYJC';
      _selectedSemester = prefs.getInt('semester') ?? 1;
    });
    await _loadDates();
  }

  Future<void> _loadDates() async {
    final prefs = await SharedPreferences.getInstance();
    String? start;
    String? end;
    if (_collegeType == 'junior') {
      start = prefs.getString('junior_term_start_$_selectedTerm');
      end = prefs.getString('junior_term_end_$_selectedTerm');
    } else {
      start = prefs.getString('semester_start_$_selectedSemester');
      end = prefs.getString('semester_end_$_selectedSemester');
    }
    if (!mounted) return;
    if (start != null && end != null) {
      setState(() {
        _startDate = DateTime.parse(start!);
        _endDate = DateTime.parse(end!);
      });
    } else if (widget.isEditMode) {
      // The dates on screen belong to the semester just left. Saved under this
      // one, they would put all of its records out of range.
      setState(() {
        _startDate = null;
        _endDate = null;
      });
    }
  }

  Future<void> _pickDate(bool isStartDate) async {
    DateTime minDate = isStartDate
        ? DateTime(2020)
        : (_startDate ?? DateTime(2020));
    DateTime maxDate = isStartDate
        ? (_endDate ?? DateTime(2030))
        : DateTime(2030);

    DateTime initial = isStartDate
        ? (_startDate ?? DateTime.now())
        : (_endDate ?? DateTime.now());
    if (initial.isBefore(minDate)) initial = minDate;
    if (initial.isAfter(maxDate)) initial = maxDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: minDate,
      lastDate: maxDate,
    );

    if (picked != null) {
      setState(() {
        if (isStartDate) {
          _startDate = picked;
        } else {
          _endDate = picked;
        }
      });
    }
  }

  Future<void> _saveAndNext() async {
    // Block re-entry: the import below is the slow, side-effecting part and a
    // double-tap must not run it twice.
    if (_isSaving) return;

    if (_nameController.text.trim().isEmpty ||
        _courseController.text.trim().isEmpty ||
        _yearController.text.trim().isEmpty ||
        _startDate == null ||
        _endDate == null) {
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please fill all required fields, including both dates',
          ),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      await _persistAndImport();
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<bool> _confirmDeleteOutside(int count) async {
    final records = count == 1
        ? '1 attendance record falls'
        : '$count attendance records fall';
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete attendance outside these dates?'),
        content: Text(
          '$records outside the dates you chose. Saving deletes '
          '${count == 1 ? 'it' : 'them'} permanently.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save and delete'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _persistAndImport() async {
    final startStr = DateFormat('yyyy-MM-dd').format(_startDate!);
    final endStr = DateFormat('yyyy-MM-dd').format(_endDate!);
    // Use distinct term integers (11 for FYJC, 12 for SYJC) to completely
    // isolate Junior subjects, timetable, and attendance from Degree Semesters 1/2.
    final effectiveSemester = _collegeType == 'junior'
        ? (_selectedTerm == 'SYJC' ? 12 : 11)
        : _selectedSemester;

    // Ask before anything is saved, so Cancel leaves everything as it was.
    if (widget.isEditMode) {
      final outside = await AttendanceDao().countOutsideDates(
        effectiveSemester,
        startStr,
        endStr,
      );
      if (!mounted) return;
      if (outside > 0 && !await _confirmDeleteOutside(outside)) return;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('full_name', _nameController.text.trim());
    await prefs.setString('course', _courseController.text.trim());
    await prefs.setString('year', _yearController.text.trim());
    await prefs.setString('college_type', _collegeType);

    if (_collegeType == 'junior') {
      await prefs.setString('term', _selectedTerm);
      await prefs.setString('junior_term_start_$_selectedTerm', startStr);
      await prefs.setString('junior_term_end_$_selectedTerm', endStr);
      await prefs.setInt('semester', effectiveSemester);
    } else {
      await prefs.setInt('semester', _selectedSemester);
      await prefs.setString('semester_start_$_selectedSemester', startStr);
      await prefs.setString('semester_end_$_selectedSemester', endStr);
    }

    if (widget.isEditMode) {
      await AttendanceDao().deleteOutsideDates(
        effectiveSemester,
        startStr,
        endStr,
      );
    } else if (widget.prefilledData != null &&
        widget.prefilledData!['subjects'] != null) {
      final List<dynamic> subs = widget.prefilledData!['subjects'];
      if (subs.isNotEmpty) {
        await PdfAttendanceImportService().replaceSemesterFromParsedPdf(
          data: widget.prefilledData!,
          semester: effectiveSemester,
          updateSemesterBounds: false,
        );
      }
    }

    if (!mounted) return;

    // Auto-sync after saving basic info
    CloudSyncService().backupDataToCloud();

    if (widget.isEditMode) {
      Navigator.pop(context);
    } else {
      context.go('/setup/basic/criteria');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isJunior = _collegeType == 'junior';
    final colors = context.appColors;

    return SetupPage(
      title: widget.isEditMode ? 'Edit Your Details' : "Let's get to know you",
      subtitle: widget.isEditMode
          ? 'Your name, course and ${isJunior ? 'term' : 'semester'} dates'
          : null,
      onBack: () {
        if (widget.isEditMode) {
          Navigator.pop(context);
        } else {
          context.go('/setup');
        }
      },
      onNext: _saveAndNext,
      nextLabel: widget.isEditMode ? 'Save' : 'Next',
      nextLoading: _isSaving,
      child: Padding(
        // Room for the first field's label, which sits on its border.
        padding: const EdgeInsets.only(top: AppDimens.space8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.space16,
          children: [
            _inputField(_nameController, 'Full Name', theme),
            _inputField(_courseController, 'Course', theme),
            _inputField(_yearController, 'Year', theme, last: true),
            if (!_sectionFromReport)
              CollegeSectionSelector(
                isJunior: _collegeType == 'junior',
                onChanged: (junior) async {
                  setState(() {
                    _collegeType = junior ? 'junior' : 'degree';
                    // Junior terms are stored as 11 and 12, which
                    // the degree dropdown doesn't offer.
                    if (_selectedSemester > _maxSemester) {
                      _selectedSemester = 1;
                    }
                    _periodFromReport = false;
                  });
                  await _loadDates();
                },
              ),
            if (_collegeType == 'junior')
              DropdownButtonFormField<String>(
                onTap: Haptics.tap,
                initialValue: _selectedTerm,
                decoration: _inputDecoration('Term', theme).copyWith(
                  helperText: widget.prefilledData == null
                      ? null
                      : _periodFromReport
                      ? 'Detected from your report'
                      : "Couldn't read this from your report — "
                            'please check it',
                  helperMaxLines: 2,
                  helperStyle: _periodFromReport
                      ? null
                      : TextStyle(color: theme.colorScheme.error),
                ),
                dropdownColor:
                    theme.dialogTheme.backgroundColor ?? theme.cardColor,
                style: theme.textTheme.bodyLarge,
                items: const [
                  DropdownMenuItem(value: 'FYJC', child: Text('FYJC')),
                  DropdownMenuItem(value: 'SYJC', child: Text('SYJC')),
                ],
                onChanged: (value) async {
                  if (value != null) {
                    setState(() {
                      _selectedTerm = value;
                      _periodFromReport = true;
                    });
                    await _loadDates();
                  }
                },
              )
            else
              DropdownButtonFormField<int>(
                onTap: Haptics.tap,
                initialValue: _selectedSemester,
                decoration: _inputDecoration('Semester', theme).copyWith(
                  helperText: widget.prefilledData == null
                      ? null
                      : _periodFromReport
                      ? 'Detected from your report'
                      : "Couldn't read this from your report — "
                            'please check it',
                  helperMaxLines: 2,
                  helperStyle: _periodFromReport
                      ? null
                      : TextStyle(color: theme.colorScheme.error),
                ),
                dropdownColor:
                    theme.dialogTheme.backgroundColor ?? theme.cardColor,
                // Derived from the theme, not constructed. A
                // `DropdownButton` *replaces* its text style with
                // whatever it is handed (dropdown.dart's
                // `_textStyle => widget.style ?? titleMedium`), so a
                // bare `TextStyle(color: ...)` left fontFamily null
                // and the menu items rendered blank on web — CanvasKit
                // fetches Roboto rather than shipping it. See
                //
                style: theme.textTheme.bodyLarge,
                items: List.generate(
                  _maxSemester,
                  (i) => DropdownMenuItem(
                    value: i + 1,
                    child: Text('Semester ${i + 1}'),
                  ),
                ),
                onChanged: (value) async {
                  if (value != null) {
                    setState(() {
                      _selectedSemester = value;
                      // Once the student picks, the field is settled
                      // and the warning has served its purpose.
                      _periodFromReport = true;
                    });
                    await _loadDates();
                  }
                },
              ),
            _dateTile(
              label: isJunior ? 'Term Start Date *' : 'Semester Start Date *',
              date: _startDate,
              onTap: () => _pickDate(true),
              theme: theme,
            ),
            _dateTile(
              label: isJunior ? 'Term End Date *' : 'Semester End Date *',
              date: _endDate,
              onTap: () => _pickDate(false),
              theme: theme,
            ),
            Container(
              padding: const EdgeInsets.all(AppDimens.space12),
              decoration: BoxDecoration(
                color: colors.warningContainer,
                borderRadius: AppDimens.brMd,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppDimens.space8,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 18,
                    color: colors.onWarningContainer,
                  ),
                  Expanded(
                    child: Text(
                      'Only lectures between these two dates are counted. '
                      'Make sure they match your report.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        height: 1.4,
                        color: colors.onWarningContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inputField(
    TextEditingController controller,
    String label,
    ThemeData theme, {
    bool last = false,
  }) {
    return TextField(
      controller: controller,
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      style: theme.textTheme.bodyLarge,
      decoration: _inputDecoration(label, theme),
    );
  }

  /// Looks and labels itself like the fields above it, but opens a calendar.
  Widget _dateTile({
    required String label,
    required DateTime? date,
    required VoidCallback onTap,
    required ThemeData theme,
  }) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppDimens.brMd,
        child: InputDecorator(
          isEmpty: date == null,
          decoration: _inputDecoration(label, theme).copyWith(
            suffixIcon: const Icon(Icons.calendar_today_rounded, size: 18),
          ),
          child: Text(
            date == null ? '' : DateFormat('dd MMM yyyy').format(date),
            style: theme.textTheme.bodyLarge,
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String label, ThemeData theme) =>
      InputDecoration(
        labelText: label,
        filled: true,
        fillColor: theme.cardColor,
      );

  @override
  void dispose() {
    _nameController.dispose();
    _courseController.dispose();
    _yearController.dispose();
    super.dispose();
  }
}
