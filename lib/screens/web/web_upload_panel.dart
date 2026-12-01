import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../services/web_report_importer.dart';
import '../../services/web_report_store.dart';
import 'web_links.dart';
import 'web_platform.dart';
import 'web_ui.dart';

enum _Phase { idle, working, error }

/// Pick or drop a report, parse it, and save it to the browser.
///
/// Lives on the home page and inside [showWebUploadDialog]; there is no
/// separate upload screen. [onImported] fires after the report is saved.
class WebUploadPanel extends StatefulWidget {
  final FutureOr<void> Function({required bool reopen}) onImported;

  /// Drops the panel chrome when hosted inside a dialog.
  final bool embedded;

  const WebUploadPanel({
    super.key,
    required this.onImported,
    this.embedded = false,
  });

  @override
  State<WebUploadPanel> createState() => _WebUploadPanelState();
}

class _WebUploadPanelState extends State<WebUploadPanel> {
  final _drop = WebDropBridge();
  late final TextEditingController _overallCtrl;
  late final TextEditingController _subjectCtrl;
  TapGestureRecognizer? _termsRecognizer;
  TapGestureRecognizer? _faqRecognizer;

  TapGestureRecognizer get _termsRec =>
      _termsRecognizer ??= (TapGestureRecognizer()..onTap = _openTerms);

  TapGestureRecognizer get _faqRec =>
      _faqRecognizer ??= (TapGestureRecognizer()..onTap = _openFaq);

  _Phase _phase = _Phase.idle;
  bool _dragging = false;
  bool _hover = false;
  bool _showSettings = false;
  String? _fileName;
  String? _error;
  int _step = 0;
  Timer? _stepTimer;

  static const _steps = [
    'Opening the PDF',
    'Reading every lecture row',
    'Counting attendance per subject',
    'Laying out your register',
  ];

  @override
  void initState() {
    super.initState();
    final existing = WebReportStore.instance.report;
    _overallCtrl = TextEditingController(
      text: (existing?.overallTarget ?? 75).toStringAsFixed(0),
    );
    _subjectCtrl = TextEditingController(
      text: existing != null && existing.subjects.isNotEmpty
          ? existing.subjects.first.requiredPercent.toStringAsFixed(0)
          : '70',
    );
    _drop.attach(
      onEnter: () {
        if (mounted) setState(() => _dragging = true);
      },
      onLeave: () {
        if (mounted) setState(() => _dragging = false);
      },
      onDrop: (name, bytes) {
        if (!mounted) return;
        setState(() => _dragging = false);
        _process(name, bytes);
      },
    );
  }

  @override
  void dispose() {
    _termsRecognizer?.dispose();
    _faqRecognizer?.dispose();
    _drop.detach();
    _stepTimer?.cancel();
    _overallCtrl.dispose();
    _subjectCtrl.dispose();
    super.dispose();
  }

  void _openTerms() {
    if (widget.embedded && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    context.go('/web/terms');
  }

  void _openFaq() {
    if (widget.embedded && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    context.go('/web/faq');
  }

  double get _overall {
    final v = double.tryParse(_overallCtrl.text) ?? 75;
    return v <= 0 ? 75 : v;
  }

  double get _subject {
    final v = double.tryParse(_subjectCtrl.text) ?? 70;
    return v <= 0 ? 70 : v;
  }

  Future<void> _pick() async {
    if (_phase == _Phase.working) return;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        withData: true,
      );
      final file = result?.files.firstOrNull;
      if (!mounted || file == null) return;
      if (file.bytes == null) {
        _fail('Could not read that file. Please try again.');
        return;
      }
      await _process(file.name, file.bytes!, fromPicker: true);
    } catch (_) {
      _fail('The file picker could not open. Please try again.');
    }
  }

  Future<void> _process(
    String name,
    Uint8List bytes, {
    bool fromPicker = false,
  }) async {
    if (_phase == _Phase.working) return;
    if (!name.toLowerCase().endsWith('.pdf')) {
      _fail('That isn\'t a PDF. Download the report as a PDF and try again.');
      return;
    }

    setState(() {
      _phase = _Phase.working;
      _fileName = name;
      _error = null;
      _step = 0;
    });
    _stepTimer?.cancel();
    _stepTimer = Timer.periodic(const Duration(milliseconds: 600), (t) {
      if (!mounted) return t.cancel();
      if (_step < _steps.length - 1) setState(() => _step++);
    });
    // Let the progress state paint before the parse occupies the thread.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (!mounted) return;

    try {
      WebReport report;
      try {
        report = await WebReportImporter.parseLocally(
          fileName: name,
          bytes: bytes,
          overallTarget: _overall,
          subjectTarget: _subject,
        );
      } on WebImportNeedsAi catch (e) {
        if (!e.canUseAi) {
          throw const WebImportException(
            'This doesn\'t look like an SVKM / Mithibai SAP attendance report. '
            'The browser version reads those on your device; other formats '
            'need the AttendEase Android app.',
          );
        }
        if (!mounted) return;
        final ok = await confirmWeb(
          context,
          title: 'Send this report for analysis?',
          message:
              'It isn\'t an SVKM / Mithibai SAP report, so your browser can\'t '
              'read it. If you continue, the PDF is sent once to the AttendEase '
              'analysis server. The results are still kept only in this browser.',
          confirmLabel: 'Send it',
        );
        if (!ok) throw const WebImportException('Upload cancelled.');
        report = await WebReportImporter.analyzeWithAi(
          fileName: name,
          bytes: bytes,
          overallTarget: _overall,
          subjectTarget: _subject,
        );
      }
      final savedInBrowser = await WebReportStore.instance.save(report);
      if (!mounted) return;
      if (!savedInBrowser) {
        _fail(
          'Could not save this report in your browser. Check available storage and try again.',
        );
        return;
      }
      _stepTimer?.cancel();
      setState(() => _phase = _Phase.idle);
      // Android Chrome can leave the Flutter surface blank after a successful
      // import from the system picker. Reopen only after the report is saved.
      await widget.onImported(reopen: fromPicker && isAndroidBrowser());
    } on WebImportException catch (e) {
      _fail(e.message);
    } catch (e) {
      debugPrint('Web import failed: $e');
      _fail('Something went wrong reading that report. Please try again.');
    }
  }

  void _fail(String message) {
    _stepTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.error;
      _error = message;
      _dragging = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    if (!widget.embedded) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.raised,
          border: Border.all(color: p.rule),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_phase == _Phase.working)
              _progress(p)
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  WebButton(
                    label: _dragging
                        ? 'Drop your PDF'
                        : 'Import attendance PDF',
                    icon: Icons.file_upload_outlined,
                    onPressed: _pick,
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => _showSettings = !_showSettings),
                    child: Text(
                      _showSettings ? 'Hide targets' : 'Set targets',
                      style: sans(13, p.accent, weight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              if (_showSettings) ...[const SizedBox(height: 12), _targets(p)],
            ],
            if (_phase == _Phase.error && _error != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(_error!, style: sans(13, p.bad, height: 1.5)),
              ),
            ],
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () => openExternal(kSapUrl),
              style: TextButton.styleFrom(foregroundColor: p.accent),
              icon: const Icon(Icons.arrow_outward_rounded, size: 16),
              label: const Text('Get your report from SAP'),
            ),
            const SizedBox(height: 6),
            const Hairline(),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(Icons.lock_outline_rounded, size: 16, color: p.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'SAP PDFs stay in this browser.',
                    style: sans(
                      13,
                      p.ink,
                      weight: FontWeight.w600,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(
                text: 'By importing, you accept the ',
                style: sans(12, p.muted, height: 1.45),
                children: [
                  TextSpan(
                    text: 'Terms and Conditions',
                    recognizer: _termsRec,
                    mouseCursor: SystemMouseCursors.click,
                    style: TextStyle(
                      decoration: TextDecoration.underline,
                      color: p.muted,
                    ),
                  ),
                  const TextSpan(text: '.'),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _slot(p),
        if (_phase == _Phase.error && _error != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: p.bad, width: 2)),
            ),
            child: Text(_error!, style: sans(13.5, p.bad, height: 1.5)),
          ),
        ],
        const SizedBox(height: 16),
        _targets(p),
        const SizedBox(height: 16),
        WebButton.secondary(
          label: 'Open SAP portal',
          leading: const SapPortalIcon(width: 26, height: 20),
          trailing: const Icon(Icons.arrow_outward_rounded, size: 15),
          onPressed: () => openExternal(kSapUrl),
        ),
        const SizedBox(height: 14),
        Text(
          'SAP reports are read and saved in this browser.',
          style: sans(12.5, p.muted, height: 1.5),
        ),
        const SizedBox(height: 8),
        Text.rich(
          TextSpan(
            text: 'By using AttendEase you accept the ',
            style: sans(12.0, p.muted, height: 1.45),
            children: [
              TextSpan(
                text: 'Terms and Conditions',
                mouseCursor: SystemMouseCursors.click,
                recognizer: _termsRec,
                style: sans(12.0, p.ink, weight: FontWeight.w600).copyWith(
                  decoration: TextDecoration.underline,
                  decorationColor: p.muted,
                ),
              ),
              const TextSpan(text: '.'),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(
            text: 'Need help? Read the ',
            style: sans(12.0, p.muted, height: 1.45),
            children: [
              TextSpan(
                text: 'Questions / FAQ',
                mouseCursor: SystemMouseCursors.click,
                recognizer: _faqRec,
                style: sans(12.0, p.ink, weight: FontWeight.w600).copyWith(
                  decoration: TextDecoration.underline,
                  decorationColor: p.muted,
                ),
              ),
              const TextSpan(text: '.'),
            ],
          ),
        ),
      ],
    );
    return body;
  }

  Widget _slot(WebPalette p) {
    final working = _phase == _Phase.working;
    final active = _dragging || (_hover && !working);
    final narrow = webNarrow(context);
    return MouseRegion(
      cursor: working ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: working ? null : _pick,
        child: RepaintBoundary(
          child: CustomPaint(
            foregroundPainter: _DashedBorder(
              color: active ? p.accent : p.ruleStrong,
              radius: 12,
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              constraints: BoxConstraints(minHeight: narrow ? 145 : 174),
              padding: EdgeInsets.all(narrow ? 14 : 19),
              decoration: BoxDecoration(
                color: active ? p.accentSoft : p.paper,
                borderRadius: BorderRadius.circular(12),
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: working ? _progress(p) : _idle(p),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _idle(WebPalette p) {
    return Column(
      key: const ValueKey('idle'),
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.description_outlined, size: 23, color: p.accent),
        const SizedBox(height: 8),
        Text(
          _dragging
              ? 'Let go to read it.'
              // Phones have no drag and drop; don't ask for one.
              : (webNarrow(context)
                    ? 'Add your attendance PDF'
                    : 'Drop your report here.'),
          style: display(
            webNarrow(context) ? 20 : 24,
            p.ink,
            weight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Use the detailed attendance report from SAP.',
          style: sans(14, p.muted, height: 1.5),
        ),
        const SizedBox(height: 13),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            WebButton(
              label: 'Choose PDF',
              icon: Icons.upload_outlined,
              onPressed: _pick,
            ),
            if (!webNarrow(context))
              Text('or drop it here', style: sans(13, p.muted)),
          ],
        ),
      ],
    );
  }

  Widget _progress(WebPalette p) {
    return Column(
      key: const ValueKey('working'),
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _fileName ?? 'report.pdf',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: display(20, p.ink, weight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        LinearProgressIndicator(
          minHeight: 2,
          backgroundColor: p.rule,
          color: p.ink,
        ),
        const SizedBox(height: 18),
        for (var i = 0; i < _steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    i < _step ? '✓' : (i == _step ? '→' : '·'),
                    style: sans(
                      13.5,
                      i < _step ? p.good : (i == _step ? p.ink : p.faint),
                      weight: FontWeight.w700,
                    ),
                  ),
                ),
                Flexible(
                  child: Text(
                    _steps[i],
                    style: sans(
                      13.5,
                      i <= _step ? p.ink : p.faint,
                      weight: i == _step ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _targets(WebPalette p) {
    final enabled = _phase != _Phase.working;
    if (webNarrow(context)) {
      Widget field(String label, TextEditingController c) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: sans(13, p.muted)),
            const SizedBox(height: 6),
            WebPercentField(controller: c, enabled: enabled),
          ],
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('TARGETS', style: caps(p.muted)),
          const SizedBox(height: 10),
          Row(
            children: [
              field('Overall', _overallCtrl),
              const SizedBox(width: 12),
              field('Each subject', _subjectCtrl),
            ],
          ),
        ],
      );
    }
    return Wrap(
      spacing: 18,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('TARGETS', style: caps(p.muted)),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Overall', style: sans(13.5, p.ink)),
            const SizedBox(width: 10),
            SizedBox(
              width: 78,
              child: WebPercentField(
                controller: _overallCtrl,
                enabled: enabled,
              ),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Each subject', style: sans(13.5, p.ink)),
            const SizedBox(width: 10),
            SizedBox(
              width: 78,
              child: WebPercentField(
                controller: _subjectCtrl,
                enabled: enabled,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A dashed rounded rectangle, like a cut-here line on a form.
class _DashedBorder extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedBorder({required this.color, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75),
          Radius.circular(radius),
        ),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
        d += 11;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) =>
      old.color != color || old.radius != radius;
}

/// Opens the uploader in a dialog. Resolves true once a report was saved.
Future<bool> showWebUploadDialog(BuildContext context) async {
  final result = await showWebDialog<bool>(
    context: context,
    maxWidth: 540,
    builder: (ctx) {
      final p = WebPalette.of(ctx);
      return SingleChildScrollView(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    'A newer report',
                    style: display(22, p.ink, weight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  icon: Icon(Icons.close_rounded, color: p.muted, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'It replaces the one saved in this browser, along with any '
              'changes you made in the calendar.',
              style: sans(14, p.muted, height: 1.5),
            ),
            const SizedBox(height: 20),
            WebUploadPanel(
              embedded: true,
              onImported: ({required reopen}) async {
                final route = ModalRoute.of(ctx);
                Navigator.of(ctx).pop(true);
                if (reopen) {
                  await route?.completed;
                  reopenWebPage();
                }
              },
            ),
          ],
        ),
      );
    },
  );
  return result ?? false;
}
