import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/subject.dart';
import '../../services/web_report_store.dart';
import '../../theme/app_breakpoints.dart';
import 'web_app_shell.dart';
import 'web_links.dart';
import 'web_share.dart';
import 'web_ui.dart';
import 'web_upload_panel.dart';

/// Report details, attendance targets and local-data controls,
/// laid out as a settings document.
class WebProfilePage extends StatelessWidget {
  const WebProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: WebReportStore.instance,
      builder: (context, _) {
        final r = WebReportStore.instance.report;
        if (r == null) return const SizedBox.shrink();
        final p = WebPalette.of(context);
        final narrow = AppBreakpoints.isWebMobile(context);
        final sub = [
          if (r.program.isNotEmpty) titleCase(r.program),
          if (r.periodLabel.isNotEmpty) r.periodLabel,
          if (r.academicYear.isNotEmpty) r.academicYear,
        ].join('  ·  ');
        return WebPageScaffold(
          maxWidth: 980,
          children: [
            WebScreenHeading(
              title: 'Profile',
              description:
                  'Manage your report, attendance targets, and browser data.',
              action: WebWhatsAppShareButton(compact: narrow),
              actionBesideTitle: narrow,
            ),
            SizedBox(height: narrow ? 18 : 26),
            WebPanel(
              padding: EdgeInsets.all(narrow ? 16 : 20),
              child: Row(
                children: [
                  Container(
                    width: narrow ? 42 : 50,
                    height: narrow ? 42 : 50,
                    decoration: BoxDecoration(
                      color: p.accentSoft,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.person_outline_rounded, color: p.accent),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.studentName.isEmpty
                              ? 'Your report'
                              : titleCase(r.studentName),
                          style: display(
                            narrow ? 20 : 24,
                            p.ink,
                            weight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (sub.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(sub, style: sans(13, p.muted, height: 1.4)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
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
            _Block(
              title: 'Your data',
              note: 'Your report and edits are saved in this browser.',
              stacked: true,
              child: _DataActions(report: r),
            ),
            const _Block(
              title: 'Links',
              stacked: true,
              last: true,
              child: _Links(),
            ),
          ],
        );
      },
    );
  }
}

/// A settings group that stacks its heading above the controls on phones.
class _Block extends StatelessWidget {
  final String title;
  final String? note;
  final Widget child;
  final bool stacked;
  final bool last;

  const _Block({
    required this.title,
    required this.child,
    this.note,
    this.stacked = false,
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
      padding: EdgeInsets.only(bottom: last ? 0 : 16),
      child: WebPanel(
        padding: EdgeInsets.all(narrow ? 16 : 22),
        child: narrow || stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  head,
                  SizedBox(height: stacked ? 16 : 12),
                  child,
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(flex: 3, child: head),
                  const SizedBox(width: 24),
                  Expanded(flex: 7, child: child),
                ],
              ),
      ),
    );
  }
}

/// A label / value line with a rule beneath.
class _Line extends StatelessWidget {
  final String label;
  final Widget value;
  final bool fact;
  const _Line({required this.label, required this.value}) : fact = false;
  const _Line.fact({required this.label, required this.value}) : fact = true;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final description = Text(label, style: sans(14, p.muted, height: 1.4));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          // Facts have short labels and potentially long values. If both
          // cannot fit, give the value its own line before breaking the text.
          child: fact
              ? Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  runSpacing: 4,
                  children: [description, value],
                )
              : Row(
                  children: [
                    Expanded(flex: 3, child: description),
                    const SizedBox(width: 16),
                    Flexible(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: value,
                      ),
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
    Widget v(String s) =>
        Text(s, style: sans(14, p.ink, weight: FontWeight.w500, height: 1.4));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r.startDate.isNotEmpty)
          _Line.fact(
            label: 'Period',
            value: v(
              '${formatReportDate(r.startDate)} – ${formatReportDate(r.endDate)}',
            ),
          ),
        if (r.collegeType.isNotEmpty)
          _Line.fact(
            label: 'College',
            value: v(r.isJunior ? 'Junior college' : 'Degree college'),
          ),
        _Line.fact(label: 'Subjects', value: v('${r.subjects.length}')),
        if (r.hasDailyRecords)
          _Line.fact(label: 'Lectures', value: v('${r.lectures.length}')),
        _Line.fact(
          label: 'Read',
          value: v(r.source == 'ai' ? 'By the AI service' : 'On this device'),
        ),
        _Line.fact(label: 'File', value: v(r.fileName)),
        _Line.fact(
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
    final saved = await finishWebReportEdit(
      context,
      WebReportStore.instance.setAllSubjectTargets(v),
      success: 'Every subject now targets ${v.toStringAsFixed(0)}%.',
    );
    if (!mounted || !saved) return;
    _allCtrl.clear();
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
          Wrap(
            alignment: webNarrow(context)
                ? WrapAlignment.start
                : WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Text('Set every subject to', style: sans(13.5, p.muted)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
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
  final Future<bool> Function(double) onCommit;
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

  Future<void> _commit() async {
    final v = double.tryParse(_ctrl.text);
    if (v == null || v <= 0) {
      _ctrl.text = _text;
      return;
    }
    if (v != widget.value) {
      final saved = await finishWebReportEdit(context, widget.onCommit(v));
      if (!saved && mounted && _ctrl.text == v.toStringAsFixed(0)) {
        _ctrl.text = _text;
      }
    }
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
    if (!ok || !context.mounted) return;
    final deleted = await finishWebReportEdit(
      context,
      WebReportStore.instance.clear(),
      failure: 'Could not delete the saved report. Please try again.',
    );
    if (deleted && context.mounted) context.go('/web/home');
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
    if (!ok || !context.mounted) return;
    await finishWebReportEdit(
      context,
      WebReportStore.instance.revertAllEdits(),
      success: 'Edits undone.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final edits = report.editedCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProfileActionRow(
          icon: const Icon(Icons.upload_file_outlined),
          title: 'Replace report',
          description: 'Upload a newer SAP attendance PDF.',
          action: WebButton.secondary(
            label: 'Choose PDF',
            onPressed: () async {
              final ok = await showWebUploadDialog(context);
              if (ok && context.mounted) {
                showWebToast(context, 'Report replaced.');
              }
            },
          ),
        ),
        const Hairline(),
        if (report.simulatedCount > 0) ...[
          _ProfileActionRow(
            icon: const Icon(Icons.science_outlined),
            title: 'Calendar simulation',
            description:
                '${report.simulatedCount} simulated lecture'
                '${report.simulatedCount == 1 ? '' : 's'}.',
            action: WebButton.secondary(
              label: 'Clear simulation',
              onPressed: () => finishWebReportEdit(
                context,
                WebReportStore.instance.clearSimulation(),
                success: 'Back to the real report.',
              ),
            ),
          ),
          const Hairline(),
        ],
        if (edits > 0) ...[
          _ProfileActionRow(
            icon: const Icon(Icons.edit_calendar_outlined),
            title: 'Calendar edits',
            description: '$edits lecture${edits == 1 ? '' : 's'} changed.',
            action: WebButton.secondary(
              label: 'Undo all',
              onPressed: () => _revert(context),
            ),
          ),
          const Hairline(),
        ],
        _ProfileActionRow(
          icon: Icon(Icons.delete_outline_rounded, color: p.bad),
          title: 'Delete saved report',
          description: 'Remove the report, attendance targets, and edits.',
          action: TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(78, 44),
              foregroundColor: p.bad,
              textStyle: sans(14, p.bad, weight: FontWeight.w600),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: p.bad.withValues(alpha: 0.42)),
              ),
            ),
            onPressed: () => _delete(context),
            child: const Text('Delete'),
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
    final links = [
      _ProfileActionRow(
        title: 'Android app',
        description: 'Track your attendance daily with the app.',
        icon: const GooglePlayIcon(size: 17),
        onTap: () => openExternal(kPlayUrl),
        external: true,
      ),
      _ProfileActionRow(
        title: 'SAP portal',
        description: 'Download your latest attendance report.',
        icon: const SapPortalIcon(),
        onTap: () => openExternal(kSapUrl),
        external: true,
      ),
      _ProfileActionRow(
        title: 'Terms',
        description: 'Read the terms of use and privacy information.',
        icon: const Icon(Icons.description_outlined),
        onTap: () => context.go('/web/terms'),
      ),
      _ProfileActionRow(
        title: 'FAQ',
        description: 'Find answers about reports, data, and attendance.',
        icon: const Icon(Icons.help_outline_rounded),
        onTap: () => context.go('/web/faq'),
      ),
      _ProfileActionRow(
        title: 'Privacy Policy',
        description: 'See how AttendEase handles reports and account data.',
        icon: const Icon(Icons.privacy_tip_outlined),
        onTap: () =>
            openExternal(Uri.base.resolve('/privacy-policy').toString()),
        external: true,
      ),
      _ProfileActionRow(
        title: 'Delete Account & Data',
        description: 'Find account and data deletion instructions.',
        icon: const Icon(Icons.delete_outline_rounded),
        onTap: () =>
            openExternal(Uri.base.resolve('/delete-account').toString()),
        external: true,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, link) in links.indexed) ...[
          if (index > 0) const Hairline(),
          link,
        ],
        const SizedBox(height: 10),
        const Hairline(),
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Text(
            'AttendEase is an automated tool and can make mistakes. Always '
            'check your attendance against official college records.',
            style: sans(12.5, p.faint, height: 1.5),
          ),
        ),
      ],
    );
  }
}

class _ProfileActionRow extends StatelessWidget {
  final Widget icon;
  final String title;
  final String description;
  final Widget? action;
  final VoidCallback? onTap;
  final bool external;

  const _ProfileActionRow({
    required this.icon,
    required this.title,
    required this.description,
    this.action,
    this.onTap,
    this.external = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final details = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: p.sunken,
            borderRadius: BorderRadius.circular(10),
          ),
          child: IconTheme(
            data: IconThemeData(size: 18, color: p.muted),
            child: Center(child: icon),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: sans(14, p.ink, weight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(description, style: sans(13, p.muted, height: 1.4)),
            ],
          ),
        ),
      ],
    );
    final trailing =
        action ??
        Icon(
          external ? Icons.arrow_outward_rounded : Icons.chevron_right_rounded,
          color: p.faint,
          size: external ? 17 : 20,
        );
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: LayoutBuilder(
        builder: (context, bounds) => action != null && bounds.maxWidth < 400
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  details,
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.only(left: 48),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: trailing,
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(child: details),
                  const SizedBox(width: 16),
                  trailing,
                ],
              ),
      ),
    );
    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      hoverColor: p.sunken,
      child: content,
    );
  }
}
