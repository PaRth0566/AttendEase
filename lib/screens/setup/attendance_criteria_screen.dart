import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/app_refresh_bus.dart';
import '../../services/attendance_preferences_service.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../theme/app_breakpoints.dart';
import '../../widgets/app_buttons.dart';

class AttendanceCriteriaScreen extends StatefulWidget {
  final bool isEditMode;

  const AttendanceCriteriaScreen({super.key, this.isEditMode = false});

  @override
  State<AttendanceCriteriaScreen> createState() =>
      _AttendanceCriteriaScreenState();
}

class _AttendanceCriteriaScreenState extends State<AttendanceCriteriaScreen> {
  final TextEditingController overallController = TextEditingController();
  final TextEditingController subjectController = TextEditingController();
  final AttendancePreferencesService _preferencesService =
      AttendancePreferencesService();

  String _collegeType = 'degree';

  @override
  void initState() {
    super.initState();
    _loadSavedData();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    final colType = prefs.getString('college_type') ?? 'degree';

    // Pre-fill defaults first - the user can always edit them.
    overallController.text = AttendancePreferencesService.defaultOverall
        .toStringAsFixed(0);
    subjectController.text = AttendancePreferencesService.defaultSubject
        .toStringAsFixed(0);

    // Override with previously saved values if available.
    final overall = prefs.getDouble(AttendancePreferencesService.overallKey);
    final subject = prefs.getDouble(AttendancePreferencesService.subjectKey);

    if (mounted) {
      setState(() {
        _collegeType = colType;
      });
      if (overall != null) {
        overallController.text = overall.toStringAsFixed(
          overall.truncateToDouble() == overall ? 0 : 1,
        );
      }
      if (subject != null) {
        subjectController.text = subject.toStringAsFixed(
          subject.truncateToDouble() == subject ? 0 : 1,
        );
      }
    }
  }

  Future<void> _saveData() async {
    final overall = double.tryParse(overallController.text.trim());

    if (overall == null || overall <= 0 || overall > 100) {
      _showError('Percentage must be between 1 and 100');
      return;
    }

    if (_collegeType == 'junior') {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(AttendancePreferencesService.overallKey, overall);
    } else {
      final subject = double.tryParse(subjectController.text.trim());
      if (subject == null) {
        _showError('Please enter valid percentages');
        return;
      }
      if (subject <= 0 || subject > 100) {
        _showError('Percentage must be between 1 and 100');
        return;
      }

      await _preferencesService.save(
        overallPercent: overall,
        subjectPercent: subject,
      );
    }

    // Dashboard and Profile stay mounted behind this edit screen. Re-read the
    // saved overall target and the updated per-subject targets immediately so
    // every insight and skip calculation uses the new criteria.
    AppRefreshBus.instance.refreshAll();

    if (!mounted) return;

    if (widget.isEditMode) {
      // Auto-sync after editing criteria
      CloudSyncService().backupDataToCloud();

      Haptics.success();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Attendance criteria saved')),
      );
      Navigator.pop(context);
    } else {
      context.go('/setup/basic/criteria/subjects');
    }
  }

  void _showError(String message) {
    Haptics.error();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  InputDecoration _inputStyle(String hint, ThemeData theme) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(
        color: theme.textTheme.bodyMedium?.color,
        fontWeight: FontWeight.normal,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: theme.dividerColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: theme.dividerColor), // ✅ Dynamic border
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: theme.colorScheme.primary, width: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor, // ✅ Dynamic Background
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
      ),
      // Two text fields with no scroll view could not survive the soft
      // keyboard. The LayoutBuilder keeps the nav buttons pinned to the bottom
      // on a tall screen (minHeight + spaceBetween) while letting the whole
      // column scroll once the keyboard shrinks the viewport — a Spacer cannot
      // do that job inside a scroll view.
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: AppBreakpoints.isMobile(context) ? 24 : 40,
                  vertical: 16,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight - 32,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Attendance Requirements',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: theme.textTheme.bodyLarge?.color,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _collegeType == 'junior'
                                ? 'Default requirement is 75% overall — edit it to match your college requirements.'
                                : 'Default values are pre-filled — edit them to match your college requirements.',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: theme.textTheme.bodyMedium?.color
                                  ?.withValues(alpha: 0.7),
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 24),

                          Text(
                            'Overall Attendance Required (%)',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: theme.textTheme.bodyMedium?.color,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: overallController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            style: TextStyle(
                              color: theme.textTheme.bodyLarge?.color,
                            ),
                            decoration: _inputStyle('e.g. 75 (default)', theme),
                          ),

                          if (_collegeType != 'junior') ...[
                            const SizedBox(height: 24),
                            Text(
                              'Minimum Attendance Per Subject (%)',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: theme.textTheme.bodyMedium?.color,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: subjectController,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              style: TextStyle(
                                color: theme.textTheme.bodyLarge?.color,
                              ),
                              decoration: _inputStyle(
                                'e.g. 70 (default)',
                                theme,
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                        ],
                      ),

                      SetupNavButtons(
                        onBack: () => Navigator.pop(context),
                        onNext: _saveData,
                        nextLabel: widget.isEditMode ? 'Save Changes' : 'Next',
                      ),
                    ],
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
