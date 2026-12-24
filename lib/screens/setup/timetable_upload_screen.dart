import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/cloud_sync_service.dart';
import '../../services/haptics.dart';
import '../../services/timetable_learner.dart' show clockLabel;
import '../../services/timetable_upload.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../widgets/app_overlays.dart';
import '../../widgets/setup_page.dart';
import '../../widgets/timetable_questions.dart' show weekdayName;

/// Lets the student pick a photo or PDF of their timetable, reads it, and has
/// them check the result. True once it is saved.
Future<bool> uploadTimetable(BuildContext context) async {
  const upload = TimetableUpload();
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  void say(String message) => messenger.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 6)),
  );

  final TimetableDraft draft;
  var waiting = false;
  try {
    final bytes = await upload.pick();
    if (bytes == null || !context.mounted) return false;
    waiting = true;
    unawaited(
      showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const PopScope(
          canPop: false,
          child: AlertDialog(
            content: Row(
              children: [
                CircularProgressIndicator(),
                SizedBox(width: AppDimens.space20),
                Expanded(child: Text('Reading your timetable…')),
              ],
            ),
          ),
        ),
      ),
    );
    draft = await upload.read(bytes).timeout(const Duration(seconds: 90));
  } on FormatException catch (e) {
    Haptics.error();
    say(e.message);
    return false;
  } catch (_) {
    Haptics.error();
    say('That file couldn\'t be read. Try a clear photo or a screenshot.');
    return false;
  } finally {
    if (waiting) navigator.pop();
  }
  final saved = await navigator.push<bool>(
    MaterialPageRoute(builder: (_) => TimetableReviewScreen(draft: draft)),
  );
  if (saved ?? false) say('Timetable saved. Your forecast now uses it.');
  return saved ?? false;
}

/// The timetable as it was read. Lectures that need a look are marked; tapping
/// any lecture changes it.
class TimetableReviewScreen extends StatefulWidget {
  const TimetableReviewScreen({super.key, required this.draft, this.onSave});

  final TimetableDraft draft;

  @visibleForTesting
  final Future<void> Function(TimetableDraft draft)? onSave;

  @override
  State<TimetableReviewScreen> createState() => _TimetableReviewScreenState();
}

class _TimetableReviewScreenState extends State<TimetableReviewScreen> {
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await (widget.onSave ?? const TimetableUpload().save)(widget.draft);
      if (widget.onSave == null) {
        unawaited(CloudSyncService().backupDataToCloud());
      }
      if (!mounted) return;
      Haptics.success();
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      Haptics.error();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your timetable couldn\'t be saved. Please try again.'),
        ),
      );
    }
  }

  Future<void> _change(int day, DraftLecture lecture) async {
    final picked = await showAppModalSheet<_Pick>(
      context: context,
      builder: (_) => _SubjectSheet(
        title: '${weekdayName(day)} at ${clockLabel(lecture.minute)}',
        subjects: widget.draft.subjects,
        selected: lecture.subject,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final subject = picked.subject;
      if (subject == null) {
        widget.draft.days[day]!.remove(lecture);
        return;
      }
      // One name on the timetable is one subject, so the first answer settles
      // every other lecture still waiting under it.
      if (lecture.subject == null) {
        for (final other in widget.draft.days.values.expand((d) => d)) {
          if (other.label == lecture.label) other.subject ??= subject;
        }
      }
      lecture
        ..subject = subject
        ..printed = null
        ..misprint = false
        ..unseen = false
        ..added = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.draft.needingLook;
    return SetupPage(
      title: 'Check your timetable',
      subtitle: look == 0
          ? 'Tap any lecture to change it.'
          : look == 1
          ? 'One lecture is worth a look. Tap it to change it.'
          : '$look lectures are worth a look. Tap one to change it.',
      onBack: () => Navigator.of(context).pop(false),
      onNext: _saving ? null : _save,
      nextLabel: 'Save',
      nextLoading: _saving,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.space12,
        children: [
          for (final MapEntry(key: day, value: lectures)
              in widget.draft.days.entries)
            _DayCard(
              day: day,
              lectures: lectures,
              onTap: (lecture) => _change(day, lecture),
            ),
        ],
      ),
    );
  }
}

class _DayCard extends StatelessWidget {
  const _DayCard({
    required this.day,
    required this.lectures,
    required this.onTap,
  });

  final int day;
  final List<DraftLecture> lectures;
  final ValueChanged<DraftLecture> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.space16,
              AppDimens.space12,
              AppDimens.space16,
              AppDimens.space4,
            ),
            child: Text(weekdayName(day), style: theme.textTheme.titleMedium),
          ),
          if (lectures.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppDimens.space16,
                0,
                AppDimens.space16,
                AppDimens.space16,
              ),
              child: Text('No lectures', style: theme.textTheme.bodyMedium),
            ),
          for (final lecture in lectures)
            _LectureRow(lecture: lecture, onTap: () => onTap(lecture)),
        ],
      ),
    );
  }
}

class _LectureRow extends StatelessWidget {
  const _LectureRow({required this.lecture, required this.onTap});

  final DraftLecture lecture;
  final VoidCallback onTap;

  String? get _note {
    if (lecture.printed case final printed?) {
      return 'SAP shows this here. Your timetable says $printed.';
    }
    if (lecture.subject == null) {
      return 'Not in your SAP reports yet. It\'s matched once it appears, '
          'or tap to choose.';
    }
    if (lecture.added) {
      return 'SAP shows this every week, but it wasn\'t found on your '
          'timetable.';
    }
    if (lecture.misprint) {
      return 'The teacher here takes another subject. Is this right?';
    }
    return lecture.unseen
        ? 'Your timetable says ${lecture.label}. SAP hasn\'t shown a lecture '
              'here yet, so check this one.'
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = _note;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.space16,
            vertical: AppDimens.space8,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 76,
                child: Text(
                  clockLabel(lecture.minute),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lecture.subject ?? lecture.label,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (note != null)
                      Text(
                        note,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: context.appColors.warning,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppDimens.space8),
              Icon(
                Icons.edit_outlined,
                size: 18,
                color: theme.textTheme.bodySmall?.color,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the student chose; a null subject takes the lecture off.
class _Pick {
  const _Pick(this.subject);
  final String? subject;
}

class _SubjectSheet extends StatelessWidget {
  const _SubjectSheet({
    required this.title,
    required this.subjects,
    required this.selected,
  });

  final String title;
  final List<String> subjects;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppDimens.space16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.space20,
              AppDimens.space8,
              AppDimens.space20,
              AppDimens.space8,
            ),
            child: Text(title, style: theme.textTheme.titleLarge),
          ),
          for (final subject in subjects)
            ListTile(
              title: Text(subject),
              trailing: subject == selected
                  ? Icon(Icons.check_rounded, color: theme.colorScheme.primary)
                  : null,
              onTap: () => Navigator.of(context).pop(_Pick(subject)),
            ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: const Text('No lecture then'),
            onTap: () => Navigator.of(context).pop(const _Pick(null)),
          ),
        ],
      ),
    );
  }
}
