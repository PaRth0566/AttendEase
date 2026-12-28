import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/app_refresh_bus.dart';
import '../../services/attendance_preferences_service.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/setup_page.dart';
import '../../theme/glass_surface.dart';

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

  @override
  void dispose() {
    overallController.dispose();
    subjectController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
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

    if (overall == null || !(overall >= 1 && overall <= 100)) {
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
      if (!(subject >= 1 && subject <= 100)) {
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Attendance targets saved')));
      context.popOnce();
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

  @override
  Widget build(BuildContext context) {
    final isJunior = _collegeType == 'junior';
    return SetupPage(
      title: 'Attendance Targets',
      subtitle: 'Set these to match your college\'s rules.',
      onBack: () => Navigator.pop(context),
      onNext: _saveData,
      nextLabel: widget.isEditMode ? 'Save' : 'Next',
      child: Card(
        margin: EdgeInsets.zero,
        child: Column(
          children: [
            _TargetRow(
              title: 'Overall',
              detail: 'All your lectures together',
              controller: overallController,
              onSubmitted: isJunior ? _saveData : null,
            ),
            if (!isJunior) ...[
              const Divider(height: 1, indent: 16),
              _TargetRow(
                title: 'Each subject',
                detail: 'Minimum in every subject',
                controller: subjectController,
                onSubmitted: _saveData,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What a target is for, with its percentage beside it.
class _TargetRow extends StatelessWidget {
  const _TargetRow({
    required this.title,
    required this.detail,
    required this.controller,
    this.onSubmitted,
  });

  final String title;
  final String detail;
  final TextEditingController controller;

  /// Null moves on to the next field.
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(AppDimens.space16),
      child: Row(
        spacing: AppDimens.space16,
        children: [
          Expanded(
            child: ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppDimens.space2,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 104,
            child: Semantics(
              label: '$title. $detail',
              child: TextField(
                controller: controller,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                // Some keyboards offer a comma for the decimal point.
                inputFormatters: [
                  TextInputFormatter.withFunction(
                    (_, next) =>
                        next.copyWith(text: next.text.replaceAll(',', '.')),
                  ),
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  LengthLimitingTextInputFormatter(5),
                ],
                textInputAction: onSubmitted == null
                    ? TextInputAction.next
                    : TextInputAction.done,
                onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: Glass.sunken(theme.brightness),
                  suffixText: '%',
                  suffixStyle: theme.textTheme.bodyLarge,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
