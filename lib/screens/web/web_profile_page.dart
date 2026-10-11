import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/theme_provider.dart';
import 'web_app_shell.dart';
import 'web_home_page.dart' show openExternal, kPlayUrl, kSapUrl;
import 'web_ui.dart';
import 'web_upload_panel.dart';

/// Report details, attendance targets, appearance and local-data controls,
/// laid out as a settings document.
class WebProfilePage extends StatelessWidget {
  const WebProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([WebReportStore.instance, themeProvider]),
      builder: (context, _) {
        final r = WebReportStore.instance.report;
        if (r == null) return const SizedBox.shrink();
        final p = WebPalette.of(context);
        final narrow = AppBreakpoints.isWebMobile(context);
        final sub = [
          if (r.program.isNotEmpty) titleCase(r.program),
          if (r.semester.isNotEmpty) 'Semester ${r.semester}',
          if (r.academicYear.isNotEmpty) r.academicYear,
        ].join('  ·  ');
        return WebPageScaffold(
          maxWidth: 980,
          children: [
            Text(
              r.studentName.isEmpty ? 'Your profile' : titleCase(r.studentName),
              style: display(
                narrow ? 30 : 40,
                p.ink,
                weight: FontWeight.w700,
                height: 1.1,
              ),
            ),
            if (sub.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(sub, style: sans(14, p.muted, height: 1.5)),
            ],
            SizedBox(height: narrow ? 28 : 48),
            _Block(
              title: 'Report',
              note: 'What was read from your PDF.',
              child: _ReportFacts(report: r),
            ),
            _Block(
              title: 'Targets',
              note: r.isJunior
                  ? 'Junior college is held to 75% overall.'
                  : 'Every subject is measured against its own target.',
              child: _Targets(report: r),
            ),
            _Block(title: 'Appearance', child: const _Appearance()),
            _Block(
              title: 'Your data',
              note: 'Kept in this browser only.',
              child: _DataActions(report: r),
            ),
            const _Block(title: 'Links', last: true, child: _Links()),
          ],
        );
      },
    );
  }
}

/// A settings section: title on the left, content on the right, ruled above.
class _Block extends StatelessWidget {
  final String title;
  final String? note;
  final Widget child;
  final bool last;

  const _Block({
    required this.title,
    required this.child,
    this.note,
    this.last = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = AppBreakpoints.isWebMobile(context);
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: display(22, p.ink, weight: FontWeight.w600)),
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(note!, style: sans(13, p.muted, height: 1.45)),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : (narrow ? 36 : 56)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Hairline(strong: true),
          const SizedBox(height: 20),
          if (narrow) ...[
            head,
            const SizedBox(height: 16),
            child,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 250, child: head),
                const SizedBox(width: 40),
                Expanded(child: child),
              ],
            ),
        ],
      ),
    );
  }
}

/// A label / value line with a rule beneath.
class _Line extends StatelessWidget {
  final String label;
  final Widget value;
  const _Line({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(label, style: sans(14, p.muted, height: 1.4)),
              ),
              const SizedBox(width: 16),
              Flexible(
                flex: 2,
                child: Align(alignment: Alignment.centerRight, child: value),
              ),
            ],
          ),
        ),
        const Hairline(),
      ],
    );
  }
}

class _ReportFacts extends StatelessWidget {
  final WebReport report;
  const _ReportFacts({required this.report});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = report;
    Widget v(String s) => Text(
      s,
      textAlign: TextAlign.right,
      style: sans(14, p.ink, weight: FontWeight.w500, height: 1.4),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r.startDate.isNotEmpty)
          _Line(
            label: 'Period',
            value: v(
              '${formatReportDate(r.startDate)} – ${formatReportDate(r.endDate)}',
            ),
          ),
        if (r.collegeType.isNotEmpty)
          _Line(
            label: 'College',
            value: v(r.isJunior ? 'Junior college' : 'Degree college'),
          ),
        _Line(label: 'Subjects', value: v('${r.subjects.length}')),
        if (r.hasDailyRecords)
          _Line(label: 'Lectures', value: v('${r.lectures.length}')),
        _Line(
          label: 'Read',
          value: v(r.source == 'ai' ? 'By the AI service' : 'On this device'),
        ),
        _Line(label: 'File', value: v(r.fileName)),
        _Line(
          label: 'Added',
          value: v(DateFormat('d MMM yyyy, h:mm a').format(r.uploadedAt)),
        ),
      ],
    );
  }
}

// ── Targets ─────────────────────────────────────────────────────────────────

class _Targets extends StatefulWidget {
  final WebReport report;
  const _Targets({required this.report});

  @override
  State<_Targets> createState() => _TargetsState();
}

class _TargetsState extends State<_Targets> {
  final _allCtrl = TextEditingController();

  @override
  void dispose() {
    _allCtrl.dispose();
    super.dispose();
  }

  Future<void> _applyAll() async {
    final v = double.tryParse(_allCtrl.text);
    if (v == null || v <= 0) return;
    await WebReportStore.instance.setAllSubjectTargets(v);
    _allCtrl.clear();
    if (mounted) {
      showWebToast(
        context,
        'Every subject now targets ${v.toStringAsFixed(0)}%.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final r = widget.report;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Line(
          label: 'Overall',
          value: r.isJunior
              ? Text(
                  '75% (fixed)',
                  style: sans(14, p.ink, weight: FontWeight.w600),
                )
              : _TargetInput(
                  value: r.overallTarget,
                  onCommit: WebReportStore.instance.setOverallTarget,
                ),
        ),
        if (!r.isJunior) ...[
          for (final s in r.subjects) _SubjectTarget(subject: s),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text('Set every subject to', style: sans(13.5, p.muted)),
              const SizedBox(width: 10),
              SizedBox(
                width: 78,
                child: WebPercentField(
                  controller: _allCtrl,
                  onSubmitted: (_) => _applyAll(),
                ),
              ),
              const SizedBox(width: 10),
              WebButton.secondary(
                label: 'Apply',
                compact: true,
                onPressed: _applyAll,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _SubjectTarget extends StatelessWidget {
  final Subject subject;
  const _SubjectTarget({required this.subject});

  @override
  Widget build(BuildContext context) {
    return _Line(
      label: subject.name,
      value: _TargetInput(
        value: subject.requiredPercent,
        onCommit: (v) =>
            WebReportStore.instance.setSubjectTarget(subject.id!, v),
      ),
    );
  }
}

/// A percent field that saves on Enter or when it loses focus.
class _TargetInput extends StatefulWidget {
  final double value;
  final Future<void> Function(double) onCommit;
  const _TargetInput({required this.value, required this.onCommit});

  @override
  State<_TargetInput> createState() => _TargetInputState();
}

class _TargetInputState extends State<_TargetInput> {
  late final TextEditingController _ctrl;
  final _focus = FocusNode();

  String get _text => widget.value.toStringAsFixed(0);

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: _text);
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_TargetInput old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && _ctrl.text != _text) _ctrl.text = _text;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final v = double.tryParse(_ctrl.text);
    if (v == null || v <= 0) {
      _ctrl.text = _text;
      return;
    }
    if (v != widget.value) widget.onCommit(v);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 78,
      child: WebPercentField(
        controller: _ctrl,
        focusNode: _focus,
        onSubmitted: (_) => _commit(),
      ),
    );
  }
}

// ── Appearance ──────────────────────────────────────────────────────────────

class _Appearance extends StatelessWidget {
  const _Appearance();

  void _set(ThemeMode mode) {
    if (themeProvider.themeMode == mode) return;
    themeProvider.setThemeMode(mode);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: themeProvider,
      builder: (context, _) {
        final p = WebPalette.of(context);
        final currentMode = themeProvider.themeMode;
        const modes = [
          (ThemeMode.light, 'Paper'),
          (ThemeMode.dark, 'Ink'),
          (ThemeMode.system, 'Match my system'),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final m in modes)
              InkWell(
                mouseCursor: SystemMouseCursors.click,
                onTap: () => _set(m.$1),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: currentMode == m.$1
                                    ? p.ink
                                    : p.ruleStrong,
                                width: currentMode == m.$1 ? 5 : 1.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            m.$2,
                            style: sans(
                              14,
                              p.ink,
                              weight: currentMode == m.$1
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Hairline(),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

// ── Data ────────────────────────────────────────────────────────────────────

class _DataActions extends StatelessWidget {
  final WebReport report;
  const _DataActions({required this.report});

  Future<void> _delete(BuildContext context) async {
    final ok = await confirmWeb(
      context,
      title: 'Delete your saved report?',
      message:
          'This removes the report, your targets and any calendar edits from '
          'this browser. You can add the PDF again any time.',
      confirmLabel: 'Delete',
      danger: true,
    );
    if (!ok) return;
    await WebReportStore.instance.clear();
    if (context.mounted) context.go('/web/home');
  }

  Future<void> _revert(BuildContext context) async {
    final n = report.editedCount;
    final ok = await confirmWeb(
      context,
      title: 'Undo your calendar edits?',
      message:
          '$n lecture${n == 1 ? '' : 's'} will go back to what the report said.',
      confirmLabel: 'Undo edits',
    );
    if (!ok) return;
    await WebReportStore.instance.revertAllEdits();
    if (context.mounted) showWebToast(context, 'Edits undone.');
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final edits = report.editedCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Nothing here is uploaded or synced, and no account exists. Clearing '
          'this site\'s data in your browser removes it too.',
          style: sans(14, p.ink, height: 1.55),
        ),
        const SizedBox(height: 10),
        const Hairline(),
        _Line(
          label: 'Add a newer report',
          value: WebButton.secondary(
            label: 'Choose PDF',
            compact: true,
            onPressed: () async {
              final ok = await showWebUploadDialog(context);
              if (ok && context.mounted) {
                showWebToast(context, 'Report replaced.');
              }
            },
          ),
        ),
        if (report.simulatedCount > 0)
          _Line(
            label:
                '${report.simulatedCount} simulated lecture'
                '${report.simulatedCount == 1 ? '' : 's'} from the calendar',
            value: WebLink(
              label: 'Clear simulation',
              size: 14,
              onTap: () async {
                await WebReportStore.instance.clearSimulation();
                if (context.mounted) {
                  showWebToast(context, 'Back to the real report.');
                }
              },
            ),
          ),
        if (edits > 0)
          _Line(
            label:
                '$edits lecture${edits == 1 ? '' : 's'} changed in the calendar',
            value: WebLink(
              label: 'Undo all',
              size: 14,
              onTap: () => _revert(context),
            ),
          ),
        _Line(
          label: 'Remove the report from this browser',
          value: WebButton.danger(
            label: 'Delete',
            compact: true,
            onPressed: () => _delete(context),
          ),
        ),
      ],
    );
  }
}

// ── Links ───────────────────────────────────────────────────────────────────

class _Links extends StatelessWidget {
  const _Links();

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Line(
          label: 'The full app, for marking attendance daily',
          value: WebButton.secondary(
            label: 'Android app',
            compact: true,
            leading: const GooglePlayIcon(size: 15),
            trailing: const Icon(Icons.arrow_outward_rounded, size: 14),
            onPressed: () => openExternal(kPlayUrl),
          ),
        ),
        _Line(
          label: 'Download your latest report',
          value: WebButton.secondary(
            label: 'SAP portal',
            compact: true,
            leading: const SapPortalIcon(width: 22, height: 18),
            trailing: const Icon(Icons.arrow_outward_rounded, size: 14),
            onPressed: () => openExternal(kSapUrl),
          ),
        ),
        _Line(
          label: 'Usage terms, liability & privacy disclaimers',
          value: WebButton.secondary(
            label: 'Terms',
            compact: true,
            icon: Icons.description_outlined,
            onPressed: () => context.go('/web/terms'),
          ),
        ),
        _Line(
          label: 'Questions about safety, data & how it works',
          value: WebButton.secondary(
            label: 'FAQ',
            compact: true,
            icon: Icons.help_outline_rounded,
            onPressed: () => context.go('/web/faq'),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'AttendEase is an automated tool and can make mistakes. Always check '
          'your attendance against official college records.',
          style: sans(12.5, p.faint, height: 1.5),
        ),
      ],
    );
  }
}
