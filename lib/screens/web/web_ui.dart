import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';

import '../../theme/theme_provider.dart';
import '../../utils/percent_input_formatter.dart';
import '../../widgets/theme_crossfade.dart';
import 'web_platform.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Design language: clean, modern student portal.
//
// Warm paper, ink, hairline rules and modern geometric display typography
// (Poppins) paired with Inter for clean, legible body and tabular data.
// Colour is reserved for attendance data (present / absent / not updated);
// chrome stays ink-on-paper. Clean, deliberate, non-AI-slop.
// ─────────────────────────────────────────────────────────────────────────────

const String kDisplay = 'Poppins';
const String kSans = 'Inter';
const String kSerif = kDisplay;

class WebPalette {
  final bool dark;
  const WebPalette._(this.dark);

  static WebPalette of(BuildContext context) =>
      WebPalette._(Theme.of(context).brightness == Brightness.dark);

  Color get paper => dark ? const Color(0xFF12110F) : const Color(0xFFF6F4EE);
  Color get raised => dark ? const Color(0xFF1A1916) : const Color(0xFFFCFBF8);
  Color get sunken => dark ? const Color(0xFF211F1B) : const Color(0xFFEDEAE2);
  Color get rule => dark ? const Color(0xFF2B2925) : const Color(0xFFDDD8CD);
  Color get ruleStrong =>
      dark ? const Color(0xFF45413A) : const Color(0xFFBCB5A7);

  Color get ink => dark ? const Color(0xFFEDE9E0) : const Color(0xFF1B1A17);
  Color get muted => dark ? const Color(0xFFA7A297) : const Color(0xFF68645A);
  Color get faint => dark ? const Color(0xFF77736A) : const Color(0xFF9C968A);
  Color get onInk => paper;

  Color get good => dark ? const Color(0xFF7FCB98) : const Color(0xFF2B7748);
  Color get bad => dark ? const Color(0xFFF2875C) : const Color(0xFFBF3F0B);
  Color get warn => dark ? const Color(0xFFE3B65C) : const Color(0xFF9A5E05);
  Color get link => ink;
  Color get linkHover => dark ? Colors.white : const Color(0xFF000000);

  // Chart series, in this order only: validated as a set for colour-blind
  // separation on both surfaces. Identity, never status.
  Color get series1 => dark ? const Color(0xFF3987E5) : const Color(0xFF2A78D6);
  Color get series2 => dark ? const Color(0xFFD95926) : const Color(0xFFEB6834);
  Color get series3 => dark ? const Color(0xFF199E70) : const Color(0xFF1BAF7A);

  Color get goodSoft => good.withValues(alpha: dark ? 0.14 : 0.10);
  Color get badSoft => bad.withValues(alpha: dark ? 0.15 : 0.09);
  Color get warnSoft => warn.withValues(alpha: dark ? 0.15 : 0.11);

  Color tone(WebTone t) => switch (t) {
    WebTone.good => good,
    WebTone.warn => warn,
    WebTone.bad => bad,
    WebTone.neutral => muted,
  };

  Color toneSoft(WebTone t) => switch (t) {
    WebTone.good => goodSoft,
    WebTone.warn => warnSoft,
    WebTone.bad => badSoft,
    WebTone.neutral => sunken,
  };

  Color statusColor(String status) => switch (status) {
    'P' => good,
    'A' => bad,
    'NU' => warn,
    _ => faint,
  };
}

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
  letterSpacing: spacing ?? (size >= 36 ? -size * 0.02 : -size * 0.01),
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

enum WebTone { good, warn, bad, neutral }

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
    return math.max(0, (attended / req - total).floor());
  }
  if (target >= 100) return null;
  return -(((req * total) - attended) / (1 - req)).ceil();
}

/// One sentence for a subject or overall: what to do next.
String insightFor(int attended, int total, double target) {
  if (total == 0) return 'No lectures recorded yet.';
  final m = marginLectures(attended, total, target);
  final t = target.toStringAsFixed(0);
  if (m == null) return 'A 100% target cannot be recovered after an absence.';
  if (m > 0) {
    return 'You can miss the next $m lecture${m == 1 ? '' : 's'} and stay above $t%.';
  }
  if (m == 0) {
    return 'Right on the line. Attend the next lecture to stay at $t%.';
  }
  final n = -m;
  return 'Attend the next $n lecture${n == 1 ? '' : 's'} to reach $t%.';
}

/// The terse form used in tables: "Can miss 4", "Attend 13", "On the line".
String standingFor(int attended, int total, double target) {
  if (total == 0) return 'No lectures';
  final m = marginLectures(attended, total, target);
  if (m == null) return 'Unrecoverable';
  if (m > 0) return 'Can miss $m';
  if (m == 0) return 'On the line';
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
bool webNarrow(BuildContext context) => MediaQuery.sizeOf(context).width < 768;

/// Frosted paper: a translucent bar that blurs whatever scrolls beneath it.
/// [edge] picks which side carries the hairline.
class WebBlurBar extends StatelessWidget {
  final Widget child;
  final AxisDirection edge;

  const WebBlurBar({
    super.key,
    required this.child,
    this.edge = AxisDirection.down,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final rule = BorderSide(color: p.rule);
    // On web (especially mobile browsers), BackdropFilter requires synchronous
    // GPU framebuffer readbacks and multi-pass shader blurs on every scroll
    // event, dropping scroll framerates from 60/120fps down to 10-15fps.
    // Using a high-opacity (95%) paper background gives a pristine, frosted
    // look with zero rendering penalty and silky-smooth 60/120fps scrolling.
    return Container(
      decoration: BoxDecoration(
        color: p.paper.withValues(alpha: p.dark ? 0.94 : 0.96),
        border: edge == AxisDirection.down
            ? Border(bottom: rule)
            : Border(top: rule),
      ),
      child: child,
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
    final narrow = MediaQuery.sizeOf(context).width < 768;
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: display(narrow ? 22 : 26, p.ink, weight: FontWeight.w600),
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
        const Hairline(strong: true),
        const SizedBox(height: 18),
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

/// Ink-filled primary, ruled secondary, or vermilion danger.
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
      _BtnKind.primary => (p.ink, p.onInk, null),
      _BtnKind.secondary => (p.raised, p.ink, p.ruleStrong),
      _BtnKind.danger => (p.bad, p.dark ? p.paper : Colors.white, null),
    };
    return TextButton(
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
          (s) =>
              s.contains(WidgetState.disabled) ? bg.withValues(alpha: 0.4) : bg,
        ),
        foregroundColor: WidgetStatePropertyAll(fg),
        overlayColor: WidgetStatePropertyAll(
          (_kind == _BtnKind.secondary ? p.ink : p.paper).withValues(
            alpha: 0.08,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: border == null
                ? BorderSide.none
                : BorderSide(color: border, width: 1.2),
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
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
          if (trailing != null) ...[const SizedBox(width: 7), trailing!],
        ],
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
      child: GestureDetector(
        onTap: widget.onTap,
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
            tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
            duration: const Duration(milliseconds: 600),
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

/// A slightly lifted sheet with a hairline edge. Used sparingly.
class WebPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const WebPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.raised,
        border: Border.all(color: p.rule),
        borderRadius: BorderRadius.circular(8),
      ),
      child: child,
    );
  }
}

/// "AttendEase" set in Poppins with bold / regular weight contrast.
class WebWordmark extends StatelessWidget {
  final VoidCallback? onTap;
  final double size;
  const WebWordmark({super.key, this.onTap, this.size = 25});

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final text = Text.rich(
      TextSpan(
        text: 'Attend',
        style: display(size, p.ink, weight: FontWeight.w700, spacing: -0.4),
        children: [
          TextSpan(
            text: 'Ease',
            style: display(size, p.ink, weight: FontWeight.w400, spacing: -0.4),
          ),
        ],
      ),
    );
    if (onTap == null) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: text),
    );
  }
}

/// Light/dark switch that uses the app-wide crossfade.
class WebThemeToggle extends StatelessWidget {
  const WebThemeToggle({super.key});

  static void toggle(BuildContext context) {
    final next = themeProvider.isDarkMode ? ThemeMode.light : ThemeMode.dark;
    final controller = ThemeCrossfade.maybeOf(context);
    if (controller != null) {
      controller.crossfade(() => themeProvider.setThemeMode(next));
    } else {
      themeProvider.setThemeMode(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    final dark = themeProvider.isDarkMode;
    final btn = IconButton(
      onPressed: () => toggle(context),
      style: IconButton.styleFrom(
        foregroundColor: p.ink,
        hoverColor: p.sunken,
      ),
      icon: Icon(
        dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
        size: 19,
      ),
    );
    if (webNarrow(context)) return btn;
    return Tooltip(
      message: dark ? 'Light mode' : 'Dark mode',
      child: btn,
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

  const WebPercentField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hint,
    this.enabled = true,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    final p = WebPalette.of(context);
    OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: c, width: w),
    );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      onSubmitted: onSubmitted,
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
        fillColor: p.raised,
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

/// A sheet that rises from the bottom, for phone-width windows.
Future<T?> showWebSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) async {
  final p = WebPalette.of(context);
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
      backgroundColor: p.raised,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: p.ruleStrong),
      ),
      builder: (ctx) {
        final cp = WebPalette.of(ctx);
        return Padding(
          // Lift above the on-screen keyboard when a field has focus.
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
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
        );
      },
    );
  } finally {
    history.dispose();
  }
}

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
    return await showDialog<T>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (ctx) {
        final p = WebPalette.of(ctx);
        return Dialog(
          backgroundColor: p.raised,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: p.ruleStrong),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: SelectionArea(child: builder(ctx)),
          ),
        );
      },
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
      return Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: display(22, p.ink, weight: FontWeight.w600)),
            const SizedBox(height: 10),
            Text(message, style: sans(14, p.muted, height: 1.55)),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                WebButton.secondary(
                  label: 'Cancel',
                  compact: true,
                  onPressed: () => Navigator.of(ctx).pop(false),
                ),
                const SizedBox(width: 8),
                danger
                    ? WebButton.danger(
                        label: confirmLabel,
                        compact: true,
                        onPressed: () => Navigator.of(ctx).pop(true),
                      )
                    : WebButton(
                        label: confirmLabel,
                        compact: true,
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
              ],
            ),
          ],
        ),
      );
    },
  );
  return result ?? false;
}

void showWebToast(BuildContext context, String message) {
  final p = WebPalette.of(context);
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        width: 360,
        elevation: 0,
        backgroundColor: p.ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        content: Text(message, style: sans(14, p.onInk)),
      ),
    );
}
