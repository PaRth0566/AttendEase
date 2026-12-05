import 'package:flutter/material.dart';

Color attendanceHistoryColor(Brightness brightness) =>
    brightness == Brightness.dark
    ? const Color(0xFFE1E9FF)
    : const Color(0xFF28354A);

/// Scenario line colors in the order used by the attendance projection.
List<Color> attendanceSeriesColors(Brightness brightness) =>
    brightness == Brightness.dark
    ? const [Color(0xFFA2B6FF), Color(0xFFF4A17E), Color(0xFF75D4AD)]
    : const [Color(0xFF254CCD), Color(0xFFBE4B24), Color(0xFF208663)];
