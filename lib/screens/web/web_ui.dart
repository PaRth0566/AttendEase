import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';

import '../../theme/theme_provider.dart';
import '../../theme/app_breakpoints.dart';
import '../../utils/percent_input_formatter.dart';
import '../../widgets/app_tooltip.dart';
import '../../widgets/theme_crossfade.dart';
import 'web_glass.dart';
import 'web_palette.dart';
import 'web_platform.dart';
import 'web_rendering.dart';

export 'web_glass.dart'
    show
        GlassBackdrop,
        GlassDepth,
        GlassFlow,
        GlassFlowTarget,
        GlassPress,
        GlassReveal,
        GlassSegments,
        GlassSurface;
export 'web_palette.dart';
export '../../widgets/app_tooltip.dart';

const String kDisplay = 'Plus Jakarta Sans';
const String kSans = 'Inter';
const String kSerif = kDisplay;

// ── Type ────────────────────────────────────────────────────────────────────

TextStyle display(
  double size,
  Color color, {
  FontWeight weight = FontWeight.w600,
  bool italic = false,
  double? height,
  double? spacing,
}) => TextStyle(
  fontFamily: kDisplay,
  fontSize: size,
  fontWeight: weight,
  fontStyle: italic ? FontStyle.italic : FontStyle.normal,
  height: height,
  letterSpacing: spacing,
  color: color,
);

/// Display style (aliased to [display] for backwards compatibility).
TextStyle serif(
  double size,
  Color color, {
  FontWeight weight = FontWeight.w600,
  bool italic = false,
  double? height,
  double? spacing,
}) => display(
  size,
  color,
  weight: weight,
  italic: italic,
  height: height,
  spacing: spacing,
);

TextStyle sans(
  double size,
  Color color, {
  FontWeight weight = FontWeight.w400,
  double? height,
  bool tabular = false,
  double spacing = 0,
  TextDecoration? decoration,
  Color? decorationColor,
}) => TextStyle(
  fontFamily: kSans,
  fontSize: size,
  fontWeight: weight,
  height: height,
  letterSpacing: spacing,
  color: color,
  decoration: decoration,
  decorationColor: decorationColor ?? color,
  fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
);

/// Small capitals for column headings and labels. Pass upper-case text.
TextStyle caps(Color color) =>
    sans(11, color, weight: FontWeight.w600, spacing: 0.9);

// ─────────────────────────────────────────────────────────────────────────────
// Attendance logic shared by the web screens
// ─────────────────────────────────────────────────────────────────────────────

/// On target is good; within 5 points below is a warning; further is bad.
WebTone toneFor(double percent, double target, {bool hasData = true}) {
  if (!hasData) return WebTone.neutral;
  if (percent >= target - 1e-9) return WebTone.good;
  if (percent >= target - 5) return WebTone.warn;
  return WebTone.bad;
}

double percentOf(int attended, int total) =>
    total == 0 ? 0 : attended / total * 100;

/// How many lectures can be missed (positive) or must be attended (negative)
/// to sit exactly at [target]. Null when the target cannot be recovered.
int? marginLectures(int attended, int total, double target) {
  if (total == 0) return 0;
  final req = target / 100;
  if (req <= 0) return total;
  if (percentOf(attended, total) >= target - 1e-9) {
    return math.max(0, (attended / req - total + 1e-9).floor());
  }
  if (target >= 100) return null;
  return -((((req * total) - attended) / (1 - req)) - 1e-9).ceil();
}

/// One sentence for a subject or overall: what to do next.
String insightFor(int attended, int total, double target) {
  if (total == 0) return 'No lectures recorded yet.';
  if (target <= 0) return 'There is no minimum attendance target.';
  final m = marginLectures(attended, total, target);
  final t = formatPercent(target);
  if (m == null) return 'A 100% target cannot be recovered after an absence.';
  if (m > 0) {
    return 'You can miss the next $m lecture${m == 1 ? '' : 's'} and stay at or above $t.';
  }
  if (m == 0) {
    return 'Attend the next lecture to stay at or above $t.';
  }
  final n = -m;
  return 'Attend the next $n lecture${n == 1 ? '' : 's'} to reach $t.';
}

/// The terse form used in tables: "Can miss 4", "Attend 13", "Attend next".
String standingFor(int attended, int total, double target) {
  if (total == 0) return 'No lectures';
  if (target <= 0) return 'No minimum';
  final m = marginLectures(attended, total, target);
  if (m == null) return 'Unrecoverable';
  if (m > 0) return 'Can miss $m';
  if (m == 0) return 'Attend next';
  return 'Attend ${-m}';
}

// ─────────────────────────────────────────────────────────────────────────────
// Formatting
// ─────────────────────────────────────────────────────────────────────────────

/// ISO dates become "12 Aug 2025"; anything else (AI free text) is kept.
String formatReportDate(String raw) {
  final d = DateTime.tryParse(raw.trim());
  return d == null ? raw.trim() : DateFormat('d MMM yyyy').format(d);
}

String formatPercent(double p) => p == p.roundToDouble()
    ? '${p.toStringAsFixed(0)}%'
    : '${p.toStringAsFixed(1)}%';

String firstNameOf(String full) {
  final parts = full.trim().split(RegExp(r'\s+'));
  if (parts.isEmpty || parts.first.isEmpty) return '';
  final f = parts.first;
  return f[0].toUpperCase() + f.substring(1).toLowerCase();
}

String initialsOf(String full) {
  final parts = full
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return 'AE';
  if (parts.length == 1) return parts.first[0].toUpperCase();
  return (parts.first[0] + parts.last[0]).toUpperCase();
}

/// SAP reports shout names and programmes in capitals ("PARTH MEHTA"); soften
/// those to Title Case. Text that already has mixed case ("B.Tech") is kept.
String titleCase(String s) {
  if (s != s.toUpperCase()) return s.trim();
  return s
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}

String shortTime(String t) =>
    t.replaceFirstMapped(RegExp(r'^(\d{1,2}:\d{2}):\d{2}'), (m) => m.group(1)!);

String statusWord(String s) => switch (s) {
  'P' => 'Present',
  'A' => 'Absent',
  'NU' => 'Not updated',
  _ => 'Not conducted',
};

// ─────────────────────────────────────────────────────────────────────────────
// Primitives
// ─────────────────────────────────────────────────────────────────────────────

/// Phone-width browser window. Mirrors `AppBreakpoints.isWebMobile`.
bool webNarrow(BuildContext context) => AppBreakpoints.isWebMobile(context);

/// Avoid covering the active field when a landscape keyboard leaves only a few lines.
bool webKeyboardCrowdsHeader(BuildContext context) {
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  return keyboard > 0 && MediaQuery.sizeOf(context).height - keyboard < 240;
}

/// Compact, equal-width controls with balanced rows and a fixed gap.
class WebControlGrid extends StatelessWidget {
  const WebControlGrid({
    super.key,
    required this.minItemWidth,
    required this.children,
    this.maxColumns = 7,
    this.singleRow = false,
  });

  final double minItemWidth;
  final List<Widget> children;
  final int maxColumns;
  final bool singleRow;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    const gap = 8.0;
    final textScale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return LayoutBuilder(
      builder: (context, constraints) {
        final minWidth = minItemWidth * math.max(1.0, textScale);
        final width = constraints.maxWidth;
        final capacity = singleRow
            ? children.length
            : ((width + gap) / (minWidth + gap)).floor().clamp(1, maxColumns);
        final rows = (children.length / capacity).ceil();
        final columns = (children.length / rows).ceil();
        final itemWidth = math.min(
          minWidth + 16 * math.max(1.0, textScale),
          (width - (columns - 1) * gap) / columns,
        );
        final lines = <Widget>[];
        var start = 0;
        for (var row = 0; row < rows; row++) {
          final count =
              children.length ~/ rows + (row < children.length % rows ? 1 : 0);
          if (row > 0) lines.add(const SizedBox(height: gap));
          lines.add(
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: gap,
              children: [
                for (final child in children.getRange(start, start + count))
                  SizedBox(width: itemWidth, child: child),
              ],
            ),
          );
          start += count;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: lines,
        );
      },
    );
  }
}

class WebChoiceChip extends StatelessWidget {
  const WebChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.compactLabel = false,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final bool compactLabel;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final text = Text(
      label,
      textAlign: TextAlign.center,
      // ChoiceChip defaults to a single line even with an explicit break.
      maxLines: compactLabel ? 2 : null,
    );
    TextStyle style(Color color) => sans(
      compactLabel ? 12 : 13,
      color,
      weight: FontWeight.w600,
      height: compactLabel ? 1.15 : null,
    );
    return GlassFlowTarget(
      selected: selected,
      color: p.accent,
      label: label,
      labelStyle: style(p.accent),
      builder: (context, {required filled}) => GlassPress(
        child: Theme(
          // The glass answers the press; Material's ripple would only muddy it.
          data: Theme.of(context).copyWith(
            splashFactory: NoSplash.splashFactory,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
          ),
          child: ChoiceChip(
            label: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28),
              child: Align(
                heightFactor: 1,
                child: compactLabel
                    ? FittedBox(fit: BoxFit.scaleDown, child: text)
                    : text,
              ),
            ),
            selected: selected,
            showCheckmark: false,
            labelStyle: style(filled ? p.accent : p.ink),
            labelPadding: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
            visualDensity: VisualDensity.standard,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            // Pinned, or the chip fades through a theme colour between the two.
            color: WidgetStatePropertyAll(filled ? p.accentSoft : p.glass),
            backgroundColor: p.glass,
            selectedColor: filled ? p.accentSoft : p.glass,
            shape: const StadiumBorder(),
            side: BorderSide(color: filled ? p.accent : p.rule),
            onSelected: onSelected,
          ),
        ),
      ),
    );
  }
}

/// A dashed rounded rectangle, like a cut-here line on a form.
class WebDashedBorder extends CustomPainter {
  final Color color;
  final double radius;
  const WebDashedBorder({required this.color, required this.radius});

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
  bool shouldRepaint(WebDashedBorder old) =>
      old.color != color || old.radius != radius;
}

/// The floating glass bar at the top of every page. Its contents line up with
/// the page underneath, whose column is [contentWidth] wide.
class WebNavBar extends StatelessWidget {
  const WebNavBar({super.key, required this.child, this.contentWidth = 1120});

  final Widget child;
  final double contentWidth;

  static const double _wide = 60;
  static const double _narrow = 52;

  /// Room the bar takes, with the gap above it.
  static Size sizeOf(BuildContext context) =>
      Size.fromHeight(webNarrow(context) ? _narrow + 8 : _wide + 12);

  @override
  Widget build(BuildContext context) {
    final narrow = webNarrow(context);
    final height = narrow ? _narrow : _wide;
    final inset = narrow ? 12.0 : 20.0;
    return GlassScrollEdge(
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.only(
            top: narrow ? 8 : 12,
            left: AppBreakpoints.webGutter(context) - inset,
            right: AppBreakpoints.webGutter(context) - inset,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: contentWidth + inset * 2),
              child: GlassSurface(
                depth: GlassDepth.bar,
                radius: BorderRadius.circular(height / 2),
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox(
                    height: height,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: inset,
                        right: narrow ? 6 : 10,
                      ),
                      child: child,
                    ),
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

class WebScreenHeading extends StatelessWidget {
  const WebScreenHeading({
    super.key,
    required this.title,
    required this.description,
    this.action,
    this.actionBesideTitle = false,
  });

  final String title;
  final String description;
  final Widget? action;
  final bool actionBesideTitle;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);
    final titleText = Semantics(
      header: true,
      child: Text(
        title,
        style: display(
          narrow ? 31 : 42,
          p.ink,
          weight: FontWeight.w700,
          spacing: -1.1,
          height: 1.1,
        ),
      ),
    );
    final trailing = action;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (trailing != null && actionBesideTitle)
          Row(
            children: [
              Expanded(child: titleText),
              const SizedBox(width: 12),
              trailing,
            ],
          )
        else
          titleText,
        const SizedBox(height: 8),
        Text(description, style: sans(14, p.muted, height: 1.5)),
      ],
    );
    if (trailing == null || actionBesideTitle) return heading;
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 480) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [heading, const SizedBox(height: 14), trailing],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 24),
            trailing,
          ],
        );
      },
    );
  }
}

class Hairline extends StatelessWidget {
  final bool vertical;
  final bool strong;
  const Hairline({super.key, this.vertical = false, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final c = strong ? p.ruleStrong : p.rule;
    return vertical
        ? Container(width: 1, color: c)
        : Container(height: 1, color: c);
  }
}

/// A display section heading on a rule, with an optional note and controls.
class WebSection extends StatelessWidget {
  final String title;
  final String? note;
  final Widget? trailing;
  final Widget child;
  final double gap;

  const WebSection({
    super.key,
    required this.title,
    required this.child,
    this.note,
    this.trailing,
    this.gap = 18,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final narrow = webNarrow(context);
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: display(
            narrow ? 23 : 28,
            p.ink,
            weight: FontWeight.w700,
            spacing: -0.7,
          ),
        ),
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(note!, style: sans(13.5, p.muted, height: 1.45)),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Hairline(),
        const SizedBox(height: 20),
        if (trailing == null)
          head
        else if (narrow) ...[
          head,
          const SizedBox(height: 12),
          Align(alignment: Alignment.centerLeft, child: trailing!),
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: head),
              const SizedBox(width: 16),
              trailing!,
            ],
          ),
        SizedBox(height: gap),
        child,
      ],
    );
  }
}

enum _BtnKind { primary, secondary, danger }

/// Accent-filled primary, ruled secondary, or vermilion danger.
class WebButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onPressed;
  final _BtnKind _kind;
  final bool compact;

  const WebButton({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.trailing,
    this.onPressed,
    this.compact = false,
  }) : _kind = _BtnKind.primary;

  const WebButton.secondary({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.trailing,
    this.onPressed,
    this.compact = false,
  }) : _kind = _BtnKind.secondary;

  const WebButton.danger({
    super.key,
    required this.label,
    this.icon,
    this.leading,
    this.trailing,
    this.onPressed,
    this.compact = false,
  }) : _kind = _BtnKind.danger;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final (Color bg, Color fg, Color? border) = switch (_kind) {
      _BtnKind.primary => (p.accent, p.onAccent, null),
      _BtnKind.secondary => (p.glass, p.ink, p.rule),
      _BtnKind.danger => (p.bad, p.dark ? p.paper : Colors.white, null),
    };
    return GlassPress(
      enabled: onPressed != null,
      child: TextButton(
        onPressed: onPressed,
        style: ButtonStyle(
          padding: WidgetStatePropertyAll(
            compact
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 9)
                : const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          ),
          minimumSize: WidgetStatePropertyAll(Size(0, compact ? 38 : 44)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.disabled)
                ? bg.withValues(alpha: bg.a * 0.4)
                : bg,
          ),
          backgroundBuilder: (context, states, child) => GlassEdge(
            strength: states.contains(WidgetState.disabled)
                ? 0.3
                : (p.dark && _kind == _BtnKind.secondary ? 0.45 : 0.8),
            child: child ?? const SizedBox.shrink(),
          ),
          foregroundColor: WidgetStatePropertyAll(fg),
          overlayColor: WidgetStatePropertyAll(
            (_kind == _BtnKind.secondary ? p.ink : p.paper).withValues(
              alpha: 0.08,
            ),
          ),
          shape: WidgetStatePropertyAll(
            StadiumBorder(
              side: border == null
                  ? BorderSide.none
                  : BorderSide(color: border),
            ),
          ),
          textStyle: WidgetStatePropertyAll(
            sans(compact ? 13.5 : 14.5, fg, weight: FontWeight.w600),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: 9),
            ] else if (icon != null) ...[
              Icon(icon, size: compact ? 16 : 18),
              const SizedBox(width: 9),
            ],
            Flexible(child: Text(label, textAlign: TextAlign.center)),
            if (trailing != null) ...[const SizedBox(width: 7), trailing!],
          ],
        ),
      ),
    );
  }
}

const String _kGooglePlaySvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="#000000">'
    '<path d="M22.018 13.298l-3.919 2.218-3.515-3.493 3.543-3.521 3.891 2.202a1.49 1.49 0 0 1 0 2.594z'
    'M1.337.924a1.486 1.486 0 0 0-.112.568v21.017c0 .217.045.419.124.6l11.155-11.087L1.337.924z'
    'm12.207 10.065l3.258-3.238L3.45.195a1.466 1.466 0 0 0-.946-.179l11.04 10.973z'
    'm0 2.067l-11 10.933c.298.036.612-.016.906-.183l13.324-7.54-3.23-3.21z"/>'
    '</svg>';

/// The official Google Play triangle logo with theme-aware ink tinting (monochrome).
class GooglePlayIcon extends StatelessWidget {
  final double size;
  final Color? color;
  const GooglePlayIcon({super.key, this.size = 15, this.color});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return SvgPicture.string(
      _kGooglePlaySvg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color ?? p.ink, BlendMode.srcIn),
    );
  }
}

/// The official SAP logo mark with theme-aware ink tinting.
class SapPortalIcon extends StatelessWidget {
  final double width;
  final double height;
  final Color? color;
  const SapPortalIcon({
    super.key,
    this.width = 22,
    this.height = 18,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Image.asset(
      'assets/icon/sap_icon.png',
      width: width,
      height: height,
      color: color ?? p.ink,
      colorBlendMode: BlendMode.srcIn,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// Underlined text link with distinct accent color. [external] adds a ↗.
class WebLink extends StatefulWidget {
  final String label;
  final VoidCallback onTap;
  final bool external;
  final Color? color;
  final double size;
  final bool underline;

  const WebLink({
    super.key,
    required this.label,
    required this.onTap,
    this.external = false,
    this.color,
    this.size = 14,
    this.underline = true,
  });

  @override
  State<WebLink> createState() => _WebLinkState();
}

class _WebLinkState extends State<WebLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final baseColor = widget.color ?? p.link;
    final hoverColor = widget.color != null
        ? widget.color!.withValues(alpha: 0.8)
        : p.linkHover;
    final c = _hover ? hoverColor : baseColor;
    final showUnderline = widget.underline || _hover;
    final decorationColor = widget.color != null
        ? c.withValues(alpha: _hover ? 1.0 : 0.6)
        : (_hover ? c : p.muted);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(3),
        child: Text.rich(
          TextSpan(
            text: widget.label,
            style: sans(
              widget.size,
              c,
              weight: FontWeight.w600,
              decoration: showUnderline
                  ? TextDecoration.underline
                  : TextDecoration.none,
              decorationColor: decorationColor,
            ),
            children: [
              if (widget.external)
                TextSpan(
                  text: ' ↗',
                  style: sans(
                    widget.size,
                    c,
                    weight: FontWeight.w600,
                    decoration: TextDecoration.none,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A status word with a small leading dot. No fill.
class WebTag extends StatelessWidget {
  final String label;
  final WebTone tone;
  const WebTag({super.key, required this.label, this.tone = WebTone.neutral});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final c = p.tone(tone);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Text(label, style: sans(13, c, weight: FontWeight.w600)),
      ],
    );
  }
}

/// A thin attendance bar with a tick where the target sits.
class WebMeter extends StatelessWidget {
  final double value;
  final Color color;
  final double? target;

  const WebMeter({
    super.key,
    required this.value,
    required this.color,
    this.target,
  });

  // No LayoutBuilder: meters sit inside IntrinsicHeight rows, which cannot
  // measure one. Fractional sizing does the same job.
  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return SizedBox(
      height: 12,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Container(height: 3, color: p.rule),
          TweenAnimationBuilder<double>(
            tween: Tween(end: value.clamp(0.0, 1.0)),
            duration: WebRendering.duration(
              context,
              const Duration(milliseconds: 300),
            ),
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => FractionallySizedBox(
              widthFactor: v,
              child: Container(height: 3, color: color),
            ),
          ),
          if (target != null)
            Align(
              alignment: Alignment(target!.clamp(0.0, 1.0) * 2 - 1, 0),
              child: Container(width: 1.5, height: 12, color: p.ink),
            ),
        ],
      ),
    );
  }
}

/// One register mark: P, A, ? (not updated) or – (not conducted).
class WebMark extends StatelessWidget {
  final String status;
  final double size;
  final bool selected;

  /// A simulated ("what if") lecture: drawn faded, with a dotted edge.
  final bool simulated;

  const WebMark({
    super.key,
    required this.status,
    this.size = 18,
    this.selected = false,
    this.simulated = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final c = p.statusColor(status);
    final letter = switch (status) {
      'P' => 'P',
      'A' => 'A',
      'NU' => '?',
      _ => '–',
    };
    final mark = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: status == 'A' && !simulated ? p.badSoft : Colors.transparent,
        border: selected ? Border.all(color: p.ink, width: 1.5) : null,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        letter,
        style: sans(size * 0.58, c, weight: FontWeight.w700, height: 1),
      ),
    );
    if (!simulated) return mark;
    return Opacity(
      opacity: 0.6,
      child: CustomPaint(
        foregroundPainter: _DottedBox(color: c),
        child: mark,
      ),
    );
  }
}

class _DottedBox extends CustomPainter {
  final Color color;
  const _DottedBox({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    final r = (Offset.zero & size).deflate(1.5);
    for (var x = r.left; x < r.right; x += 3) {
      canvas.drawLine(Offset(x, r.top), Offset(x + 1, r.top), paint);
      canvas.drawLine(Offset(x, r.bottom), Offset(x + 1, r.bottom), paint);
    }
    for (var y = r.top; y < r.bottom; y += 3) {
      canvas.drawLine(Offset(r.left, y), Offset(r.left, y + 1), paint);
      canvas.drawLine(Offset(r.right, y), Offset(r.right, y + 1), paint);
    }
  }

  @override
  bool shouldRepaint(_DottedBox old) => old.color != color;
}

/// A pane of glass resting on the page.
class WebPanel extends StatelessWidget {
  static const radius = BorderRadius.all(Radius.circular(22));

  final Widget child;
  final EdgeInsetsGeometry padding;
  const WebPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: radius,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// The AttendEase icon and wordmark used in every web header.
class WebWordmark extends StatelessWidget {
  final VoidCallback? onTap;
  const WebWordmark({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/icon/app_icon_small.png',
          width: 28,
          height: 28,
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 8),
        Flexible(
          // Fit the logo in the space left by the header actions.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(
              TextSpan(
                text: 'Attend',
                style: display(
                  21,
                  p.ink,
                  weight: FontWeight.w700,
                  spacing: -0.4,
                ),
                children: const [
                  TextSpan(
                    text: 'Ease',
                    style: TextStyle(fontWeight: FontWeight.w400),
                  ),
                ],
              ),
              maxLines: 1,
            ),
          ),
        ),
      ],
    );
    if (onTap == null) return brand;
    return Semantics(
      link: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: brand,
        ),
      ),
    );
  }
}

/// One action switches the effective brightness, including on the first visit
/// when the page follows the browser's preference.
class WebThemeToggle extends StatelessWidget {
  const WebThemeToggle({super.key});

  static void _switchTheme(BuildContext context) {
    void apply() => themeProvider.setThemeMode(
      themeProvider.isDarkMode ? ThemeMode.light : ThemeMode.dark,
    );
    final crossfade = ThemeCrossfade.maybeOf(context);
    if (crossfade == null) return apply();
    final box = context.findRenderObject() as RenderBox?;
    crossfade.crossfade(
      apply,
      origin: box == null || !box.hasSize
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final motion = WebRendering.duration(
      context,
      const Duration(milliseconds: 150),
    );
    return GlassPress(
      swell: 0.14,
      child: AppTooltipIconButton(
        glass: true,
        tooltip: p.dark ? 'Switch to light mode' : 'Switch to dark mode',
        onPressed: () => _switchTheme(context),
        style: IconButton.styleFrom(
          minimumSize: const Size.square(44),
          foregroundColor: p.ink,
          hoverColor: p.sunken,
          focusColor: p.accentSoft,
        ),
        icon: SizedBox.square(
          dimension: 20,
          child: AnimatedSwitcher(
            duration: motion,
            switchInCurve: Curves.easeInOutCubic,
            switchOutCurve: Curves.easeInOutCubic,
            child: Icon(
              p.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              key: ValueKey(p.dark),
              size: 20,
            ),
          ),
        ),
      ),
    );
  }
}

/// A quiet centred notice.
class WebEmptyState extends StatelessWidget {
  final String title;
  final String message;
  final Widget? action;

  const WebEmptyState({
    super.key,
    required this.title,
    required this.message,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: display(20, p.ink, weight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: sans(14, p.muted, height: 1.55),
            ),
          ),
          if (action != null) ...[const SizedBox(height: 18), action!],
        ],
      ),
    );
  }
}

/// Splits [children] into rows of [columns], each cell sharing the width.
/// Unlike a GridView it sizes rows to their content.
class WebGrid extends StatelessWidget {
  final int columns;
  final double gap;
  final List<Widget> children;

  const WebGrid({
    super.key,
    required this.columns,
    required this.children,
    this.gap = 16,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final cells = <Widget>[];
      for (var j = 0; j < columns; j++) {
        if (j > 0) cells.add(SizedBox(width: gap));
        cells.add(
          Expanded(
            child: i + j < children.length
                ? children[i + j]
                : const SizedBox.shrink(),
          ),
        );
      }
      if (rows.isNotEmpty) rows.add(SizedBox(height: gap));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: cells,
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

/// A compact input for a whole percentage, 0–100.
class WebPercentField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hint;
  final bool enabled;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;

  const WebPercentField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hint,
    this.enabled = true,
    this.onSubmitted,
    this.textInputAction,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c, width: w),
    );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      onSubmitted: onSubmitted,
      textInputAction: textInputAction,
      keyboardType: TextInputType.number,
      inputFormatters: const <TextInputFormatter>[PercentInputFormatter()],
      textAlign: TextAlign.right,
      cursorColor: p.ink,
      style: sans(14, p.ink, weight: FontWeight.w600, tabular: true),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: sans(14, p.faint),
        suffixText: '%',
        suffixStyle: sans(14, p.muted),
        filled: true,
        fillColor: p.glass,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
        border: b(p.ruleStrong),
        enabledBorder: b(p.ruleStrong),
        disabledBorder: b(p.rule),
        focusedBorder: b(p.ink, 1.5),
      ),
    );
  }
}

// ── Overlays ────────────────────────────────────────────────────────────────

const _sheetRadius = BorderRadius.vertical(top: Radius.circular(28));

/// A sheet that rises from the bottom, for phone-width windows.
Future<T?> showWebSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) async {
  final rootNav = Navigator.of(context, rootNavigator: true);

  late final WebModalHistory history;
  history = WebModalHistory(() {
    if (rootNav.canPop()) {
      rootNav.pop();
    }
  });

  try {
    return await showModalBottomSheet<T>(
      context: context,
      // The shell's tabs each have their own navigator, which sits beneath the
      // phone tab bar; the root one puts the sheet above everything.
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      elevation: 0,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      shape: const RoundedRectangleBorder(borderRadius: _sheetRadius),
      builder: (ctx) {
        final cp = WebPalette.of(ctx);
        return GlassSurface(
          depth: GlassDepth.sheet,
          radius: _sheetRadius,
          child: Padding(
            // Lift above the on-screen keyboard when a field has focus.
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 10),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cp.ruleStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                // Text in sheets is selectable, like the pages behind them.
                Flexible(child: SelectionArea(child: builder(ctx))),
              ],
            ),
          ),
        );
      },
    );
  } finally {
    history.dispose();
  }
}

const _dialogRadius = BorderRadius.all(Radius.circular(26));

/// A centred dialog on wide windows; a bottom sheet on phones, where a sheet
/// is reachable with a thumb and never fights the on-screen keyboard.
Future<T?> showWebDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 560,
}) async {
  if (webNarrow(context)) {
    return showWebSheet<T>(context: context, builder: builder);
  }
  final rootNav = Navigator.of(context, rootNavigator: true);

  late final WebModalHistory history;
  history = WebModalHistory(() {
    if (rootNav.canPop()) {
      rootNav.pop();
    }
  });

  try {
    final themes = InheritedTheme.capture(from: context, to: rootNav.context);
    // showDialog fades the whole route, which would hide the blur until the
    // fade ended. Here the glass itself comes in instead.
    return await showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      transitionDuration: WebRendering.duration(
        context,
        const Duration(milliseconds: 360),
      ),
      transitionBuilder: (context, animation, _, child) => ScaleTransition(
        // Springs a touch past full size, then settles.
        scale: Tween(begin: 0.90, end: 1.0).animate(
          CurvedAnimation(
            parent: animation,
            curve: const Cubic(0.2, 1.5, 0.45, 1),
            reverseCurve: Curves.easeInCubic,
          ),
        ),
        child: child,
      ),
      pageBuilder: (ctx, animation, _) => themes.wrap(
        SafeArea(
          child: Dialog(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            insetPadding: const EdgeInsets.all(16),
            shape: const RoundedRectangleBorder(borderRadius: _dialogRadius),
            child: GlassSurface(
              depth: GlassDepth.sheet,
              radius: _dialogRadius,
              reveal: CurvedAnimation(
                parent: animation,
                curve: const Interval(0, 0.6, curve: Curves.easeOut),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: SelectionArea(child: Builder(builder: builder)),
              ),
            ),
          ),
        ),
      ),
    );
  } finally {
    history.dispose();
  }
}

Future<bool> confirmWeb(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool danger = false,
}) async {
  final result = await showWebDialog<bool>(
    context: context,
    maxWidth: 440,
    builder: (ctx) {
      final p = WebPalette.of(ctx);
      void respond(bool choice) {
        if (ModalRoute.of(ctx)?.isCurrent == true) {
          Navigator.of(ctx).pop(choice);
        }
      }

      return SingleChildScrollView(
        padding: EdgeInsets.all(webNarrow(ctx) ? 18 : 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: display(22, p.ink, weight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 10),
            Text(message, style: sans(14, p.muted, height: 1.55)),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  WebButton.secondary(
                    label: 'Cancel',
                    compact: true,
                    onPressed: () => respond(false),
                  ),
                  danger
                      ? WebButton.danger(
                          label: confirmLabel,
                          compact: true,
                          onPressed: () => respond(true),
                        )
                      : WebButton(
                          label: confirmLabel,
                          compact: true,
                          onPressed: () => respond(true),
                        ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
  return result ?? false;
}

Future<bool> finishWebReportEdit(
  BuildContext context,
  Future<bool> write, {
  String? success,
  String failure = 'Could not save your changes in this browser.',
}) async {
  final saved = await write;
  final message = saved ? success : failure;
  if (context.mounted && message != null) showWebToast(context, message);
  return saved;
}

const _toastRadius = BorderRadius.all(Radius.circular(18));

void showWebToast(BuildContext context, String message) {
  final p = WebPalette.of(context);
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        width: math.min(360.0, MediaQuery.sizeOf(context).width * .92),
        elevation: 0,
        backgroundColor: Colors.transparent,
        padding: EdgeInsets.zero,
        clipBehavior: Clip.none,
        shape: const RoundedRectangleBorder(borderRadius: _toastRadius),
        content: GlassSurface(
          depth: GlassDepth.sheet,
          radius: _toastRadius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Text(
              message,
              style: sans(14, p.ink, weight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
}
