import 'package:flutter/material.dart';

import '../../theme/attendance_chart_palette.dart';

/// Shared by the public web screens and their Material overlays.
/// Keep the document colors in web/appearance.css in sync for first paint.
class WebPalette extends ThemeExtension<WebPalette> {
  final Brightness brightness;
  final double _darkness;

  const WebPalette(this.brightness)
    : _darkness = brightness == Brightness.dark ? 1 : 0;

  const WebPalette.transition(this.brightness, this._darkness);

  static WebPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<WebPalette>() ?? WebPalette(theme.brightness);
  }

  bool get dark => brightness == Brightness.dark;

  Color blend(Color light, Color dark) => switch (_darkness) {
    0 => light,
    1 => dark,
    _ => Color.lerp(light, dark, _darkness)!,
  };

  double mix(double light, double dark) => light + (dark - light) * _darkness;

  Color get paper => blend(const Color(0xFFF7F6F2), const Color(0xFF15171B));

  /// The page is a little darker toward its foot.
  Color get paperFoot =>
      blend(const Color(0xFFEAE9E4), const Color(0xFF0E0F12));

  /// Solid, for menus and anything else that has to hide what is under it.
  Color get raised => blend(Colors.white, const Color(0xFF202328));

  // Everything drawn on glass is see-through, so it takes on the light behind.
  /// A control's own fill: buttons, chips and fields.
  Color get glass => blend(const Color(0xB3FFFFFF), const Color(0x17FFFFFF));
  Color get sunken => blend(const Color(0x0E23251F), const Color(0x12FFFFFF));
  Color get rule => blend(const Color(0x1F23251F), const Color(0x21FFFFFF));
  Color get ruleStrong =>
      blend(const Color(0x5723251F), const Color(0x52FFFFFF));
  Color get ink => blend(const Color(0xFF20231F), const Color(0xFFF3F2EE));
  Color get muted => blend(const Color(0xFF4E534C), const Color(0xFFBCBFC7));
  Color get faint => blend(const Color(0xFF5A5F57), const Color(0xFFABAFB8));
  Color get accent => blend(const Color(0xFF254CCD), const Color(0xFFA2B6FF));
  Color get onAccent => blend(Colors.white, const Color(0xFF172447));
  Color get accentSoft =>
      blend(const Color(0x1A254CCD), const Color(0x29A2B6FF));
  Color get onInk => paper;

  Color get good => blend(const Color(0xFF1C5F41), const Color(0xFF88DCAB));
  Color get bad => blend(const Color(0xFFA1302A), const Color(0xFFFFA198));
  Color get warn => blend(const Color(0xFF744907), const Color(0xFFF4C675));
  Color get link => accent;
  Color get linkHover => ink;

  Color _series(int index) => blend(
    attendanceSeriesColors(Brightness.light)[index],
    attendanceSeriesColors(Brightness.dark)[index],
  );
  Color get series1 => _series(0);
  Color get series2 => _series(1);
  Color get series3 => _series(2);

  Color get goodSoft => good.withValues(alpha: 0.10 + 0.04 * _darkness);
  Color get badSoft => bad.withValues(alpha: 0.09 + 0.06 * _darkness);
  Color get warnSoft => warn.withValues(alpha: 0.11 + 0.04 * _darkness);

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
      brightness == null || brightness == this.brightness
      ? this
      : WebPalette(brightness);

  @override
  WebPalette lerp(covariant WebPalette? other, double t) => other == null
      ? this
      : WebPalette.transition(
          t < 0.5 ? brightness : other.brightness,
          (_darkness + (other._darkness - _darkness) * t).clamp(0.0, 1.0),
        );

  @override
  bool operator ==(Object other) =>
      other is WebPalette &&
      other.brightness == brightness &&
      other._darkness == _darkness;

  @override
  int get hashCode => Object.hash(brightness, _darkness);
}

enum WebTone { good, warn, bad, neutral }
