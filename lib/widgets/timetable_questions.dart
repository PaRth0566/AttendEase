import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_refresh_bus.dart';
import '../services/haptics.dart';
import '../services/timetable_learner.dart';
import '../services/timetable_memory.dart';
import '../services/timetable_service.dart';
import '../theme/app_dimens.dart';
import 'app_overlays.dart';
import 'callout_box.dart';
import '../theme/glass_surface.dart';

const _dayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// `DateTime.monday` → `Monday`.
String weekdayName(int day) => _dayNames[day - 1];

/// The pop-up on opening the app while the timetable needs the student's help.
///
/// It comes back on every open until the questions are answered, but not each
/// time the student glances at another app and returns.
class TimetablePrompt {
  TimetablePrompt._();

  static const _again = Duration(hours: 1);
  static DateTime? _lastAsked;

  @visibleForTesting
  static void resetForTest() => _lastAsked = null;

  static Future<void> maybeShow(BuildContext context, {DateTime? now}) async {
    final at = now ?? DateTime.now();
    if (_lastAsked != null && at.difference(_lastAsked!) < _again) return;
    final questions = await const TimetableService().openQuestions(now: now);
    if (questions.isEmpty || !context.mounted) return;
    _lastAsked = at;
    await askTimetableQuestions(context, questions);
  }
}

/// Asks [questions] one at a time, saving each answer as it is given.
Future<void> askTimetableQuestions(
  BuildContext context,
  List<TimetableQuestion> questions,
) async {
  final prefs = await SharedPreferences.getInstance();
  final semester = prefs.getInt('semester') ?? 1;
  if (!context.mounted) return;
  final done = await showAppModalSheet<bool>(
    context: context,
    builder: (_) => TimetableQuestionSheet(
      questions: questions,
      onAnswer: (answer) => const TimetableService().answer(semester, [answer]),
    ),
  );
  if ((done ?? false) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Thanks! Your timetable is updated.')),
    );
  }
}

/// One question to a screen, each answered with a single tap.
class TimetableQuestionSheet extends StatefulWidget {
  const TimetableQuestionSheet({
    super.key,
    required this.questions,
    required this.onAnswer,
  });

  final List<TimetableQuestion> questions;
  final Future<void> Function(SlotAnswer answer) onAnswer;

  @override
  State<TimetableQuestionSheet> createState() => _TimetableQuestionSheetState();
}

class _TimetableQuestionSheetState extends State<TimetableQuestionSheet> {
  int _index = 0;
  bool _saving = false;

  Future<void> _pick(SlotAnswer answer) async {
    if (_saving) return;
    _saving = true;
    Haptics.selection();
    try {
      await widget.onAnswer(answer);
    } catch (_) {
      if (!mounted) return;
      Navigator.of(context).pop(false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('That couldn\'t be saved. Please try again.'),
        ),
      );
      return;
    } finally {
      _saving = false;
    }
    if (!mounted) return;
    if (_index + 1 < widget.questions.length) {
      setState(() => _index++);
    } else {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final question = widget.questions[_index];
    final total = widget.questions.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space20,
        AppDimens.space24,
        AppDimens.space20,
        AppDimens.space8,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            total == 1
                ? 'Help fix your timetable'
                : 'Help fix your timetable · ${_index + 1} of $total',
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: AppDimens.space8),
          Semantics(
            header: true,
            child: Text(
              timetableQuestionTitle(question),
              style: theme.textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: AppDimens.space4),
          Text(_reason(question), style: theme.textTheme.bodyMedium),
          const SizedBox(height: AppDimens.space16),
          for (final (label, detail, answer) in _choices(question)) ...[
            _Choice(label: label, detail: detail, onTap: () => _pick(answer)),
            const SizedBox(height: AppDimens.space8),
          ],
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Ask me later'),
          ),
        ],
      ),
    );
  }

  static List<(String, String?, SlotAnswer)> _choices(TimetableQuestion q) {
    final first = q.options.firstOrNull?.subject;
    return switch (q.kind) {
      TimetableQuestionKind.which => [
        for (final o in q.options)
          (
            o.subject,
            o.seen == 0
                ? 'On your timetable'
                : '${o.seen} of the last ${q.weeks} times'
                      '${o.lastSeen == null ? '' : ', last on ${_date(o.lastSeen!)}'}',
            q.answer(o.subject),
          ),
        ('Something different every week', null, q.answer(null)),
      ],
      TimetableQuestionKind.stillOn => [
        ('Yes, it\'s still on', null, q.answer(first)),
        ('No, it\'s off my timetable', null, q.answer(null)),
      ],
      TimetableQuestionKind.extra => [
        ('Yes, add it', null, q.answer(first)),
        ('No, those were extra lectures', null, q.answer(null)),
      ],
      TimetableQuestionKind.dayQuiet => [
        ('Yes, they\'ll be back', null, q.answerDay(stillOn: true)),
        (
          'No, ${weekdayName(q.day)} is free now',
          null,
          q.answerDay(stillOn: false),
        ),
      ],
    };
  }

  static String _reason(TimetableQuestion q) => switch (q.kind) {
    TimetableQuestionKind.which =>
      'SAP hasn\'t shown the same lecture there every week.',
    TimetableQuestionKind.stillOn =>
      q.options.first.lastSeen == null
          ? 'It\'s on your timetable, but SAP hasn\'t shown it lately.'
          : 'SAP last showed it on ${_date(q.options.first.lastSeen!)}.',
    TimetableQuestionKind.extra =>
      'It isn\'t on your timetable, but SAP shows it '
          '${q.options.first.seen} of the last ${q.weeks} times.',
    TimetableQuestionKind.dayQuiet =>
      'SAP hasn\'t shown any for ${q.weeks} weeks.',
  };
}

String _date(String iso) => DateFormat('d MMM').format(DateTime.parse(iso));

/// "Which lecture is on Tuesday at 9:20 AM?"
String timetableQuestionTitle(TimetableQuestion q) {
  final day = weekdayName(q.day);
  final times = [for (final m in q.minutes) clockLabel(m)];
  final at = times.length < 2
      ? times.join()
      : '${times.sublist(0, times.length - 1).join(', ')} and ${times.last}';
  return switch (q.kind) {
    TimetableQuestionKind.which => 'Which lecture is on $day at $at?',
    TimetableQuestionKind.stillOn =>
      'Is ${q.options.first.subject} still on $day at $at?',
    TimetableQuestionKind.extra =>
      'Do you have ${q.options.first.subject} on $day at $at?',
    TimetableQuestionKind.dayQuiet => 'Do you still have lectures on $day?',
  };
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, this.detail, required this.onTap});

  final String label;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.cardTheme.color,
      clipBehavior: Clip.antiAlias,
      shape: GlassBorder(
        borderRadius: AppDimens.brMd,
        brightness: theme.brightness,
      ),
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space16,
              vertical: AppDimens.space12,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail != null)
                  Text(detail!, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Stays on a page for as long as the timetable has open questions, and takes
/// up no room otherwise.
class TimetableQuestionsCard extends StatefulWidget {
  const TimetableQuestionsCard({super.key, this.padding = EdgeInsets.zero});

  /// Kept only while the card shows.
  final EdgeInsets padding;

  @override
  State<TimetableQuestionsCard> createState() => _TimetableQuestionsCardState();
}

class _TimetableQuestionsCardState extends State<TimetableQuestionsCard> {
  List<TimetableQuestion> _questions = const [];

  @override
  void initState() {
    super.initState();
    AppRefreshBus.instance.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    AppRefreshBus.instance.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final questions = await const TimetableService().openQuestions();
      if (mounted) setState(() => _questions = questions);
    } catch (e) {
      debugPrint('[Timetable] could not check for questions: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_questions.isEmpty) return const SizedBox.shrink();
    final n = _questions.length;
    return Padding(
      padding: widget.padding,
      child: CalloutBox(
        kind: CalloutKind.warning,
        icon: Icons.event_note_rounded,
        title: n == 1
            ? 'Your timetable needs one answer'
            : 'Your timetable needs $n answers',
        message: '${timetableQuestionTitle(_questions.first)} Tap to answer.',
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => askTimetableQuestions(context, _questions),
      ),
    );
  }
}
