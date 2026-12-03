import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../database/attendance_dao.dart';
import '../../database/subject_dao.dart';
import '../../models/subject.dart';
import '../../services/attendance_report_pdf.dart';
import '../../services/haptics.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../theme/container_transform.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/callout_box.dart';
import '../../widgets/pressable.dart';
import 'subject_detail_screen.dart';

class ReportScreen extends StatefulWidget {
  final List<Subject>? overrideSubjects;
  final Map<int, Map<String, int>>? overrideStats;

  const ReportScreen({
    super.key,
    this.overrideSubjects,
    this.overrideStats,
  });

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  /// Native side in MainActivity.saveToDownloads.
  static const _downloadsChannel = MethodChannel(
    'com.parthm.attendease/downloads',
  );

  final AttendanceDao _attendanceDao = AttendanceDao();
  final SubjectDao _subjectDao = SubjectDao();

  int _reportType = 0; // 0 = Semester / Term, 1 = Custom Date Range
  int _selectedSemester = 1;
  String _collegeType = 'degree';
  String? _selectedTerm;

  DateTime? _startDate;
  DateTime? _endDate;

  /// Calendar span actually covered by attendance records for
  /// [_selectedSemester] — the first date carrying any record (P / A / NU / NC)
  /// and the last one, future-dated records included. Custom-range picking is
  /// confined to this span: a range outside it can only ever produce an empty
  /// report. Null when the semester holds no records at all.
  DateTime? _recordFirstDate;
  DateTime? _recordLastDate;
  bool _boundsLoaded = false;

  bool _isGenerating = false;
  bool _reportGenerated = false;

  List<Subject> _subjects = [];
  Map<int, Map<String, int>> _stats = {};
  double _overallPercent = 0.0;
  double _overallRequiredPercent = 75.0;
  int _totalLectures = 0;
  int _totalAttended = 0;

  /// The period the *displayed* report was generated over, captured at
  /// generation time.
  ///
  /// Read only when a breakdown card is opened, so the detail page is scoped to
  /// the report on screen rather than to whatever the pickers happen to hold
  /// now. Null range = Semester mode, which counts every record the semester
  /// holds — see [SubjectReportArgs].
  DateTimeRange? _generatedRange;
  String _generatedLabel = '';

  @override
  void initState() {
    super.initState();
    _initDefaults();
  }

  Future<void> _initDefaults() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _collegeType = prefs.getString('college_type') ?? 'degree';
      if (_collegeType == 'junior') {
        final savedTerm = prefs.getString('term')?.trim();
        if (savedTerm == 'FYJC' || savedTerm == 'SYJC') {
          _selectedTerm = savedTerm;
          _selectedSemester = savedTerm == 'SYJC' ? 12 : 11;
        } else {
          _selectedTerm = null;
        }
      } else {
        _selectedSemester = prefs.getInt('semester') ?? 1;
      }
      _overallRequiredPercent = _collegeType == 'junior'
          ? 75.0
          : (prefs.getDouble('overall_required_attendance') ?? 75.0);

      if (widget.overrideSubjects != null && widget.overrideStats != null) {
        _subjects = List.of(widget.overrideSubjects!);
        _stats = Map.of(widget.overrideStats!);
        _totalAttended = 0;
        _totalLectures = 0;
        for (final s in _subjects) {
          final stat = _stats[s.id] ?? {'attended': 0, 'total': 0};
          _totalAttended += stat['attended']!;
          _totalLectures += stat['total']!;
        }
        _overallPercent = _totalLectures == 0
            ? 0.0
            : (_totalAttended / _totalLectures) * 100;
        _reportGenerated = true;
        _boundsLoaded = true;
      }
    });
    if (widget.overrideSubjects == null) {
      await _loadRecordBounds();
    }
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  void _showMessage(String message) {
    if (!mounted) return;
    Haptics.error();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Re-reads the record span for [_selectedSemester] and drops any already
  /// picked date that the new span no longer covers — switching semesters must
  /// not leave a range behind that its own picker would now refuse.
  Future<void> _loadRecordBounds() async {
    if (_collegeType == 'junior' && _selectedTerm == null) {
      if (!mounted) return;
      setState(() {
        _recordFirstDate = null;
        _recordLastDate = null;
        _boundsLoaded = true;
        _startDate = null;
        _endDate = null;
        _reportGenerated = false;
      });
      return;
    }
    final bounds = await _attendanceDao.getAttendanceDateBoundsForSemester(
      _selectedSemester,
    );
    if (!mounted) return;

    final DateTime? first = bounds.firstDate == null
        ? null
        : _dateOnly(bounds.firstDate!);
    final DateTime? last = bounds.lastDate == null
        ? null
        : _dateOnly(bounds.lastDate!);

    bool outOfSpan(DateTime? d) {
      if (d == null) return false;
      if (first == null || last == null) return true;
      return d.isBefore(first) || d.isAfter(last);
    }

    setState(() {
      _recordFirstDate = first;
      _recordLastDate = last;
      _boundsLoaded = true;
      if (outOfSpan(_startDate)) {
        _startDate = null;
        _reportGenerated = false;
      }
      if (outOfSpan(_endDate)) {
        _endDate = null;
        _reportGenerated = false;
      }
    });
  }

  Future<void> _pickDate(bool isStart) async {
    if (_collegeType == 'junior' && _selectedTerm == null) {
      _showMessage('Please select a term (FYJC or SYJC) first');
      return;
    }
    if (!_boundsLoaded) await _loadRecordBounds();
    if (!mounted) return;

    final DateTime? first = _recordFirstDate;
    final DateTime? last = _recordLastDate;
    final String periodName = _collegeType == 'junior'
        ? (_selectedTerm ?? 'Term')
        : 'Semester $_selectedSemester';
    if (first == null || last == null) {
      _showMessage(
        'No attendance records for $periodName yet — '
        'there is no date range to pick from.',
      );
      return;
    }

    // The picker asserts on an initialDate outside [firstDate, lastDate], and
    // "today" routinely falls outside a past semester's span.
    DateTime clamp(DateTime d) =>
        d.isBefore(first) ? first : (d.isAfter(last) ? last : d);

    final DateTime initial = clamp(
      _dateOnly(isStart ? (_startDate ?? DateTime.now()) : (_endDate ?? last)),
    );

    // The full span stays selectable in both pickers, and an inverted range is
    // rejected on selection instead — so picking End first and then a later
    // Start reports the same error as the other order, rather than silently
    // greying the day out.
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked == null || !mounted) return;

    final DateTime value = _dateOnly(picked);

    if (isStart) {
      if (_endDate != null && value.isAfter(_endDate!)) {
        _showMessage('Start date cannot be after End date');
        return;
      }
      setState(() {
        _startDate = value;
        _reportGenerated = false;
      });
    } else {
      if (_startDate != null && value.isBefore(_startDate!)) {
        _showMessage('End date cannot be before Start date');
        return;
      }
      setState(() {
        _endDate = value;
        _reportGenerated = false;
      });
    }
  }

  Future<void> _generateReport({bool silent = false}) async {
    if (_collegeType == 'junior' && _selectedTerm == null) {
      _showMessage('Please select a term before generating report');
      return;
    }
    if (_reportType == 1) {
      if (_startDate == null || _endDate == null) {
        _showMessage('Please select both Start and End dates');
        return;
      }
      // Backstop for any range that turned invalid after it was picked (a
      // semester switch, a restored state). Generating on an inverted range
      // would quietly return an empty report instead of naming the problem.
      if (_endDate!.isBefore(_startDate!)) {
        _showMessage('End date cannot be before Start date');
        return;
      }
    }
    // `silent` is the re-read after returning from a breakdown card, where the
    // user may have edited a record. Flipping the button into its spinner for
    // that would read as a second, unasked-for generation.
    if (!silent) setState(() => _isGenerating = true);

    String startQuery = '';
    String endQuery = '';

    if (_reportType == 0) {
      final prefs = await SharedPreferences.getInstance();
      if (_collegeType == 'junior') {
        startQuery =
            prefs.getString('junior_term_start_$_selectedTerm') ?? '1970-01-01';
        endQuery =
            prefs.getString('junior_term_end_$_selectedTerm') ?? '2099-12-31';
      } else {
        startQuery =
            prefs.getString('semester_start_$_selectedSemester') ?? '1970-01-01';
        endQuery =
            prefs.getString('semester_end_$_selectedSemester') ?? '2099-12-31';
      }
    } else {
      startQuery = DateFormat('yyyy-MM-dd').format(_startDate!);
      endQuery = DateFormat('yyyy-MM-dd').format(_endDate!);
    }

    _subjects = await _subjectDao.getSubjectsBySemester(_selectedSemester);
    if (_reportType == 0) {
      // Semester / Term mode counts every record for the semester / term — identical to the
      // Dashboard — so the two screens never disagree.
      _stats = await _attendanceDao.getAttendanceStats(_selectedSemester);
    } else {
      _stats = await _attendanceDao.getAttendanceStatsForDateRange(
        startQuery,
        endQuery,
        _selectedSemester,
      );
    }

    // Pinned to whichever branch above actually ran, so a breakdown card opens
    // on the same period its own numbers were counted over. Semester / Term mode
    // deliberately carries no range: it counts the term/semester's whole record set,
    // not the profile's start/end window.
    _generatedRange = _reportType == 0
        ? null
        : DateTimeRange(start: _startDate!, end: _endDate!);
    _generatedLabel = _reportType == 0
        ? (_collegeType == 'junior'
              ? (_selectedTerm ?? 'Term')
              : 'Semester $_selectedSemester')
        : '${DateFormat('MMM d, yyyy').format(_startDate!)} – '
              '${DateFormat('MMM d, yyyy').format(_endDate!)}';

    _totalAttended = 0;
    _totalLectures = 0;

    for (final sub in _subjects) {
      final s = _stats[sub.id] ?? {'attended': 0, 'total': 0};
      _totalAttended += s['attended']!;
      _totalLectures += s['total']!;
    }

    _overallPercent = _totalLectures == 0
        ? 0.0
        : (_totalAttended / _totalLectures) * 100;

    if (!mounted) return;
    _subjects.sort((a, b) {
      final statA = _stats[a.id] ?? {'attended': 0, 'total': 0};
      final statB = _stats[b.id] ?? {'attended': 0, 'total': 0};
      final double percentA = statA['total'] == 0
          ? 0.0
          : (statA['attended']! / statA['total']!) * 100;
      final double percentB = statB['total'] == 0
          ? 0.0
          : (statB['attended']! / statB['total']!) * 100;
      return percentA.compareTo(percentB);
    });

    setState(() {
      _isGenerating = false;
      _reportGenerated = true;
    });
  }

  /// Opens the tapped subject's breakdown, scoped to the report on screen.
  ///
  /// Uses `push` rather than `go` for the return value: the history rows on that
  /// page are editable, so a record may have changed by the time it pops, and
  /// this report's own figures would otherwise sit stale behind it. The card is
  /// wrapped in a [ContainerTransformAnchor], so the page grows out of it and
  /// shrinks back into it exactly as on the Dashboard.
  Future<void> _openSubject(Subject subject) async {
    final bool isJunior = _collegeType == 'junior';
    final bool isOverallSafe = isJunior
        ? _overallPercent >= 75.0 - 1e-9
        : _overallPercent >= _overallRequiredPercent;
    final SubjectReportArgs args = (
      subject: subject,
      range: _generatedRange,
      label: _generatedLabel,
      collegeType: _collegeType,
      juniorOverallSafe: isJunior ? isOverallSafe : null,
    );
    await context.push('/app/profile/report/subject-detail', extra: args);
    // Only worth re-reading while results are actually on screen; a mode switch
    // while the page was open has already cleared them.
    if (!mounted || !_reportGenerated) return;
    if (widget.overrideSubjects == null) {
      await _generateReport(silent: true);
    }
  }

  void _showExportOptions() {
    showAppModalSheet(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "Export Report",
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).textTheme.bodyLarge?.color,
              ),
            ),
            const SizedBox(height: 24),
            ListTile(
              leading: Icon(
                Icons.download_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(
                "Save to Downloads",
                style: TextStyle(
                  color: Theme.of(context).textTheme.bodyLarge?.color,
                ),
              ),
              subtitle: Text(
                "Save PDF directly to your device",
                style: TextStyle(
                  color: Theme.of(context).textTheme.bodyMedium?.color,
                ),
              ),
              onTap: () {
                Navigator.pop(context);
                _processExport(isShare: false);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.share_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(
                "Share PDF",
                style: TextStyle(
                  color: Theme.of(context).textTheme.bodyLarge?.color,
                ),
              ),
              subtitle: Text(
                "Send via WhatsApp, Email, etc.",
                style: TextStyle(
                  color: Theme.of(context).textTheme.bodyMedium?.color,
                ),
              ),
              onTap: () {
                Navigator.pop(context);
                _processExport(isShare: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSemesterPicker() async {
    final theme = Theme.of(context);

    if (_collegeType == 'junior') {
      final String? picked = await showAppModalSheet<String>(
        context: context,
        builder: (ctx) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 20),
                    decoration: BoxDecoration(
                      color: theme.dividerColor,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  'Select Term',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: AppDimens.space12),
                ...['FYJC', 'SYJC'].map((t) {
                  final bool isCurrent = t == _selectedTerm;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.school_rounded,
                      color: isCurrent
                          ? theme.colorScheme.primary
                          : theme.textTheme.bodyMedium?.color,
                    ),
                    title: Text(
                      t,
                      style: TextStyle(
                        fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                        color: isCurrent ? theme.colorScheme.primary : null,
                      ),
                    ),
                    trailing: isCurrent
                        ? Icon(
                            Icons.check_rounded,
                            color: theme.colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(ctx).pop(t),
                  );
                }),
              ],
            ),
          );
        },
      );

      if (picked != null && picked != _selectedTerm) {
        setState(() {
          _selectedTerm = picked;
          _selectedSemester = picked == 'SYJC' ? 12 : 11;
          _reportGenerated = false;
        });
        await _loadRecordBounds();
      }
      return;
    }

    final int? picked = await showAppModalSheet<int>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: theme.dividerColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                'Select Semester',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: AppDimens.space12),
              ...List.generate(8, (i) {
                final int sem = i + 1;
                final bool isCurrent = sem == _selectedSemester;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.school_rounded,
                    color: isCurrent
                        ? theme.colorScheme.primary
                        : theme.textTheme.bodyMedium?.color,
                  ),
                  title: Text(
                    'Semester $sem',
                    style: TextStyle(
                      fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                      color: isCurrent ? theme.colorScheme.primary : null,
                    ),
                  ),
                  trailing: isCurrent
                      ? Icon(
                          Icons.check_rounded,
                          color: theme.colorScheme.primary,
                        )
                      : null,
                  onTap: () => Navigator.of(ctx).pop(sem),
                );
              }),
            ],
          ),
        );
      },
    );

    if (picked != null && picked != _selectedSemester) {
      setState(() {
        _selectedSemester = picked;
        _reportGenerated = false;
      });
      // The selectable span belongs to the semester, so it has to follow the
      // switch — otherwise Custom Dates keeps offering the old semester's days.
      await _loadRecordBounds();
    }
  }

  Future<void> _processExport({required bool isShare}) async {
    if (_collegeType == 'junior' && _selectedTerm == null) {
      _showMessage('Please select a term first');
      return;
    }
    showAppDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    try {
      final fileName = _reportType == 0
          ? (_collegeType == 'junior'
              ? '${_selectedTerm ?? "Term"}_Attendance_Report.pdf'
              : 'Semester_${_selectedSemester}_Attendance_Report.pdf')
          : 'Attendance_Report_'
                '${DateFormat('dd-MM-yyyy').format(_startDate!)}_to_'
                '${DateFormat('dd-MM-yyyy').format(_endDate!)}.pdf';

      final prefs = await SharedPreferences.getInstance();

      final pdfBytes = await buildAttendanceReportPdf(
        meta: ReportMeta(
          collegeType: _collegeType,
          term: _selectedTerm,
          periodKind: _reportType == 0
              ? (_collegeType == 'junior' ? 'Term' : 'Semester')
              : 'Date range',
          periodLabel: _reportType == 0
              ? (_collegeType == 'junior'
                    ? (_selectedTerm ?? 'Term')
                    : 'Semester $_selectedSemester')
              : '${DateFormat('d MMM yyyy').format(_startDate!)} – '
                    '${DateFormat('d MMM yyyy').format(_endDate!)}',
          semester: _selectedSemester,
          overallRequiredPercent: _overallRequiredPercent,
          studentName: prefs.getString('full_name')?.trim() ?? '',
          course: prefs.getString('course')?.trim() ?? '',
          year: prefs.getString('year')?.trim() ?? '',
        ),
        // _generateReport already ordered these worst-percentage-first, which is
        // the order the document should print: whatever needs action comes first.
        rows: [
          for (final sub in _subjects)
            ReportSubjectRow(
              name: sub.name,
              attended: _stats[sub.id]?['attended'] ?? 0,
              total: _stats[sub.id]?['total'] ?? 0,
              requiredPercent: sub.requiredPercent,
            ),
        ],
      );

      if (!isShare) {
        final String message;
        if (Platform.isAndroid) {
          // Android 10+: straight into Downloads through MediaStore, no
          // permission needed. It returns the name actually used, which may
          // be "… (1).pdf" when one is already there.
          final savedAs = await _downloadsChannel.invokeMethod<String>(
            'savePdf',
            {'bytes': pdfBytes, 'name': fileName},
          );
          if (savedAs != null) {
            message = 'Saved to Downloads: $savedAs';
          } else {
            // Android 7–9 has no MediaStore.Downloads; writing there needs
            // a storage permission, so let the user pick a folder in the
            // system save dialog instead (no permission either).
            final path = await FilePicker.platform.saveFile(
              dialogTitle: 'Save attendance report',
              fileName: fileName,
              type: FileType.custom,
              allowedExtensions: const ['pdf'],
              bytes: pdfBytes,
            );
            if (!mounted) return;
            if (path == null) {
              Navigator.pop(context); // cancelled in the save dialog
              return;
            }
            message = 'Report saved: $fileName';
          }
        } else {
          final directory = await getApplicationDocumentsDirectory();
          await File('${directory.path}/$fileName').writeAsBytes(pdfBytes);
          message = 'Report saved: $fileName';
        }

        if (!mounted) return;
        Navigator.pop(context);
        Haptics.success();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
        );
      } else {
        final output = await getTemporaryDirectory();
        final file = File("${output.path}/$fileName");
        await file.writeAsBytes(pdfBytes);

        if (!mounted) return;
        Navigator.pop(context);

        await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path)], text: 'My Attendance Report'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not save the report. Please try again, or use Share instead.',
          ),
          duration: Duration(seconds: 4),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          'Analytics & Reports',
          style: TextStyle(
            color: theme.textTheme.bodyLarge?.color,
            fontWeight: FontWeight.bold,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (_reportGenerated && _totalLectures > 0)
            IconButton(
              icon: Icon(
                Icons.file_download_outlined,
                color: theme.colorScheme.primary,
              ),
              onPressed: _showExportOptions,
            ),
        ],
      ),
      // Pushed screen: AppBar covers the status bar, but the scrolling body
      // still needs bottom inset protection on gesture-nav devices.
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppDimens.maxContentWide,
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                AppBreakpoints.isMobile(context)
                    ? AppDimens.space16
                    : AppDimens.space32,
                AppDimens.space12,
                AppBreakpoints.isMobile(context)
                    ? AppDimens.space16
                    : AppDimens.space32,
                AppDimens.space24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Compact Header Hero Card
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(AppDimens.radiusLg),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color:
                                (theme.textTheme.bodyMedium?.color ??
                                        theme.colorScheme.onSurface)
                                    .withAlpha(18),
                            shape: BoxShape.circle,
                            border: Border.all(color: theme.dividerColor),
                          ),
                          child: Icon(
                            Icons.insights_rounded,
                            size: 22,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Attendance Report',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Pick a range, generate your report, and export it as a polished PDF.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.textTheme.bodyMedium?.color,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(AppDimens.space16),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(AppDimens.radiusLg),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RadioGroup<int>(
                          groupValue: _reportType,
                          onChanged: (val) {
                            Haptics.selection();
                            setState(() {
                              if (val != null) {
                                _reportType = val;
                                _reportGenerated = false;
                              }
                            });
                          },
                          child: Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () => setState(() {
                                    _reportType = 0;
                                    _reportGenerated = false;
                                  }),
                                  borderRadius: BorderRadius.circular(
                                    AppDimens.radiusSm,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                      horizontal: 2,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Radio<int>(
                                          value: 0,
                                          activeColor:
                                              theme.colorScheme.primary,
                                          materialTapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            _collegeType == 'junior'
                                                ? 'Term'
                                                : 'Semester',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.bold,
                                              color: theme
                                                  .textTheme
                                                  .bodyLarge
                                                  ?.color,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: InkWell(
                                  onTap: () => setState(() {
                                    _reportType = 1;
                                    _reportGenerated = false;
                                  }),
                                  borderRadius: BorderRadius.circular(
                                    AppDimens.radiusSm,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                      horizontal: 2,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Radio<int>(
                                          value: 1,
                                          activeColor:
                                              theme.colorScheme.primary,
                                          materialTapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            'Custom Dates',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.bold,
                                              color: theme
                                                  .textTheme
                                                  .bodyLarge
                                                  ?.color,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (_reportType == 0)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                _collegeType == 'junior'
                                    ? 'Select Term: '
                                    : 'Select Semester: ',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: theme.textTheme.bodyLarge?.color,
                                ),
                              ),
                              const SizedBox(width: 12),
                              InkWell(
                                onTap: _showSemesterPicker,
                                borderRadius: BorderRadius.circular(
                                  AppDimens.radiusMd,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme.brightness == Brightness.dark
                                        ? Colors.white.withAlpha(12)
                                        : Colors.black.withAlpha(8),
                                    borderRadius: BorderRadius.circular(
                                      AppDimens.radiusMd,
                                    ),
                                    border: Border.all(
                                      color: theme.dividerColor,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.school_outlined,
                                        size: 18,
                                        color: theme.colorScheme.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        _collegeType == 'junior'
                                            ? (_selectedTerm ?? 'Select Term')
                                            : 'Semester $_selectedSemester',
                                        style: TextStyle(
                                          color:
                                              theme.textTheme.bodyLarge?.color,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        color:
                                            theme.textTheme.bodyMedium?.color,
                                        size: 20,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        else
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _pickDate(true),
                                  icon: const Icon(
                                    Icons.calendar_today_rounded,
                                    size: 16,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: theme.colorScheme.primary,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                      horizontal: 8,
                                    ),
                                    side: BorderSide(
                                      color: theme.colorScheme.primary
                                          .withAlpha(180),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppDimens.radiusMd,
                                      ),
                                    ),
                                  ),
                                  label: Text(
                                    _startDate == null
                                        ? 'Start Date'
                                        : DateFormat(
                                            'MMM dd, yyyy',
                                          ).format(_startDate!),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () => _pickDate(false),
                                  icon: const Icon(
                                    Icons.calendar_today_rounded,
                                    size: 16,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: theme.colorScheme.primary,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                      horizontal: 8,
                                    ),
                                    side: BorderSide(
                                      color: theme.colorScheme.primary
                                          .withAlpha(180),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppDimens.radiusMd,
                                      ),
                                    ),
                                  ),
                                  label: Text(
                                    _endDate == null
                                        ? 'End Date'
                                        : DateFormat(
                                            'MMM dd, yyyy',
                                          ).format(_endDate!),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        // The pickers already refuse everything outside the
                        // record span; saying what the span *is* saves the user
                        // discovering it by tapping greyed-out days.
                        if (_reportType == 1) ...[
                          const SizedBox(height: 8),
                          Text(
                            _recordFirstDate == null || _recordLastDate == null
                                ? _boundsLoaded
                                      ? _collegeType == 'junior'
                                            ? (_selectedTerm == null
                                                  ? 'Please select a term above to see available dates.'
                                                  : 'No attendance records for $_selectedTerm yet.')
                                            : 'No attendance records for Semester '
                                                  '$_selectedSemester yet.'
                                      : 'Loading available dates…'
                                : 'Records available '
                                      '${DateFormat('MMM dd, yyyy').format(_recordFirstDate!)}'
                                      ' – '
                                      '${DateFormat('MMM dd, yyyy').format(_recordLastDate!)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.textTheme.bodyMedium?.color,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _isGenerating ? null : _generateReport,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: theme.colorScheme.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppDimens.radiusMd,
                                ),
                              ),
                            ),
                            child: _isGenerating
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text(
                                    'Generate Report',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!_reportGenerated)
                    _emptyState(
                      theme: theme,
                      icon: Icons.assessment_outlined,
                      title: 'No report yet',
                      message: _collegeType == 'junior'
                          ? 'Choose a term or date range above, then tap '
                              'Generate Report to see your breakdown.'
                          : 'Choose a semester or date range above, then tap '
                              'Generate Report to see your breakdown.',
                    )
                  else if (_totalLectures == 0)
                    _emptyState(
                      theme: theme,
                      icon: Icons.event_busy_outlined,
                      title: 'No attendance data',
                      message:
                          'There are no records for this period. Try a '
                          'different range or mark some attendance first.',
                    )
                  else
                    ..._buildResults(theme, c),
                  const SizedBox(height: 12),
                  const CalloutBox(
                    kind: CalloutKind.info,
                    title: 'Note:',
                    message:
                        'Reports use the same records as your dashboard, so the '
                        'numbers always match.',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Centered icon + title + message inside the shared card shell — replaces
  /// the old bare text floating in an empty pane.
  Widget _emptyState({
    required ThemeData theme,
    required IconData icon,
    required String title,
    required String message,
  }) {
    final Color secondary =
        theme.textTheme.bodyMedium?.color ?? theme.colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space20,
        vertical: AppDimens.space24,
      ),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(AppDimens.radiusLg),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: secondary.withAlpha(20),
              shape: BoxShape.circle,
              border: Border.all(color: theme.dividerColor),
            ),
            child: Icon(icon, size: 26, color: secondary),
          ),
          const SizedBox(height: AppDimens.space12),
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: AppDimens.space6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: secondary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  /// The generated-report body: overall summary card, export button, then the
  /// per-subject breakdown cards (dashboard color split).
  List<Widget> _buildResults(ThemeData theme, AppColors c) {
    final bool isJunior = _collegeType == 'junior';
    final bool isOverallSafe = isJunior
        ? _overallPercent >= 75.0 - 1e-9
        : _overallPercent >= _overallRequiredPercent;
    final Color overallColor = isOverallSafe ? c.success : c.danger;

    return [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(AppDimens.radiusLg),
          border: Border.all(color: theme.dividerColor),
        ),
        child: Column(
          children: [
            Text(
              'Overall Attendance',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: theme.textTheme.bodyMedium?.color,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${_overallPercent.toStringAsFixed(2)}%',
                style: TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.bold,
                  color: overallColor,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '$_totalAttended / $_totalLectures Lectures Attended',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: _showExportOptions,
        icon: const Icon(Icons.ios_share_rounded, size: 18),
        label: const Text('Export & Share PDF'),
        style: OutlinedButton.styleFrom(
          foregroundColor: theme.colorScheme.primary,
          side: BorderSide(color: theme.colorScheme.primary),
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(
            child: Text(
              'Subject Breakdown',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: theme.textTheme.bodyLarge?.color,
              ),
            ),
          ),
          const SizedBox(width: AppDimens.space8),
          // The chevron on each card is small; saying it outright is what makes
          // the rows discoverable as more than a table.
          Flexible(
            child: Text(
              'Tap a subject for details',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: theme.textTheme.bodyMedium?.color,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      ..._subjects.map((sub) {
        final stat = _stats[sub.id] ?? {'attended': 0, 'total': 0};
        final attended = stat['attended']!;
        final total = stat['total']!;
        final percent = total == 0 ? 0.0 : (attended / total) * 100;
        final bool isSafe = percent >= sub.requiredPercent;
        final Color color = isJunior
            ? (theme.textTheme.bodyLarge?.color ?? theme.colorScheme.primary)
            : (isSafe ? c.success : c.danger);
        final Color barColor = isJunior
            ? (isOverallSafe
                ? const Color(0xFF49AD4F)
                : const Color(0xFFF14134))
            : (isSafe
                ? const Color(0xFF49AD4F)
                : const Color(0xFFF14134));

        return Padding(
          // The bottom gap was the Card's own `margin`, which put it inside the
          // anchor below — so the transform started from a box 8px taller than
          // the card. Moved out here, the recorded rect is the card exactly.
          padding: const EdgeInsets.only(bottom: 8),
          child: ContainerTransformAnchor(
            borderRadius: AppDimens.radiusMd,
            child: Pressable(
              borderRadius: AppDimens.brMd,
              onTap: () => _openSubject(sub),
              child: Card(
                margin: EdgeInsets.zero,
                color: theme.cardColor,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  side: BorderSide(color: theme.dividerColor),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        // Top-aligned so the percentage tracks the name's first
                        // line now that a long name wraps.
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            // Name + chevron, laid out as on the Dashboard card:
                            // Flexible (not Expanded) so a short name takes only
                            // its own width and the chevron follows it rather
                            // than parking against the percentage. The chevron is
                            // the only thing on the card saying it opens.
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Flexible(
                                  child: Text(
                                    sub.name,
                                    // Two lines: a report row is unusable if you
                                    // cannot tell which subject it belongs to.
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                      height: 1.25,
                                      color: theme.textTheme.bodyLarge?.color,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppDimens.space4),
                                // Nudged onto the first line's optical centre,
                                // since the row is top-aligned for wrapping.
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: theme.dividerColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppDimens.space8),
                          Text(
                            '${percent.toStringAsFixed(2)}%',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: color,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: total == 0 ? 0 : percent / 100,
                        color: barColor,
                        backgroundColor: theme.dividerColor,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '$attended / $total lectures',
                        style: TextStyle(
                          color: theme.textTheme.bodyMedium?.color,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    ];
  }
}
