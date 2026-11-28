import 'package:flutter/material.dart';

/// Shared by the public web screens and their Material overlays.
/// Keep the document colors in web/appearance.css in sync for first paint.
class WebPalette extends ThemeExtension<WebPalette> {
  final Brightness brightness;
  const WebPalette(this.brightness);

  static WebPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<WebPalette>() ?? WebPalette(theme.brightness);
  }

  bool get dark => brightness == Brightness.dark;

  Color get paper => dark ? const Color(0xFF15171B) : const Color(0xFFF7F6F2);
  Color get raised => dark ? const Color(0xFF202328) : Colors.white;
  Color get sunken => dark ? const Color(0xFF2A2D34) : const Color(0xFFECECE7);
  Color get rule => dark ? const Color(0xFF393D45) : const Color(0xFFDADBD4);
  Color get ruleStrong => dark ? const Color(0xFF5B606B) : const Color(0xFFAAADA5);
  Color get ink => dark ? const Color(0xFFF3F2EE) : const Color(0xFF20231F);
  Color get muted => dark ? const Color(0xFFB6B9C1) : const Color(0xFF545952);
  Color get faint => dark ? const Color(0xFFA3A7B0) : const Color(0xFF646961);
  Color get accent => dark ? const Color(0xFFA2B6FF) : const Color(0xFF254CCD);
  Color get onAccent => dark ? const Color(0xFF172447) : Colors.white;
  Color get accentSoft => dark ? const Color(0xFF2A344C) : const Color(0xFFE9EDFC);
  Color get onInk => paper;

  Color get good => dark ? const Color(0xFF88DCAB) : const Color(0xFF236B4B);
  Color get bad => dark ? const Color(0xFFFFA198) : const Color(0xFFAB352D);
  Color get warn => dark ? const Color(0xFFF4C675) : const Color(0xFF815209);
  Color get link => accent;
  Color get linkHover => ink;

  Color get series1 => dark ? const Color(0xFFA2B6FF) : const Color(0xFF254CCD);
  Color get series2 => dark ? const Color(0xFFF4A17E) : const Color(0xFFBE4B24);
  Color get series3 => dark ? const Color(0xFF75D4AD) : const Color(0xFF208663);

  Color get goodSoft => good.withValues(alpha: dark ? 0.14 : 0.10);
  Color get badSoft => bad.withValues(alpha: dark ? 0.15 : 0.09);
  Color get warnSoft => warn.withValues(alpha: dark ? 0.15 : 0.11);

  Color tone(WebTone tone) => switch (tone) {
    WebTone.good => good,
    WebTone.warn => warn,
    WebTone.bad => bad,
    WebTone.neutral => muted,
  };

  Color toneSoft(WebTone tone) => switch (tone) {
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

  @override
  WebPalette copyWith({Brightness? brightness}) =>
      WebPalette(brightness ?? this.brightness);

  @override
  WebPalette lerp(covariant WebPalette? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

enum WebTone { good, warn, bad, neutral }
